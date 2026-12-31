import logging
import os
import re
from pathlib import Path
from io import BytesIO
from urllib.parse import urlsplit
from uuid import uuid4
import httpx

from django.core.files.uploadedfile import TemporaryUploadedFile, UploadedFile
from django.http import HttpRequest, HttpResponse, JsonResponse
from django.urls import reverse
from django.utils import timezone
import qrcode
from qrcode.image.svg import SvgPathImage
from postgrest.exceptions import APIError
from storage3.exceptions import StorageApiError

from .views import (
    ApiProblem,
    COURSE_FIELDS,
    _authenticated_user,
    _json_body,
    _parse_datetime,
    _require_role,
    _token,
    _uuid,
    api_errors,
    api_methods,
)
from .supabase_client import get_supabase_client

MODULE_FIELDS = 'id,title,description,position,course_id,created_at,updated_at'
LESSON_FIELDS = (
    'id,title,position,type,notes,module_id,content_url,xp_value,comments_enabled'
)
QUIZ_FIELDS = (
    'id,title,objectives,lesson_id,xp_value,duration_minutes,created_at,updated_at'
)
QUESTION_FIELDS = 'id,question,quizzes_id,question_no'
ASSIGNMENT_FIELDS = 'id,title,questions,module_id,lesson_id,total_score,pass_mark'
UPLOAD_FIELDS = (
    'id,upload_url,user_id,module_id,xp_value,score,created_at,updated_at,assignment_id'
)
DISCUSSION_FIELDS = (
    'id,title,forum_id,profile_image,created_at,updated_at,created_by'
)
POST_FIELDS = 'id,discussion_id,user_id,body,parent_id,created_at'
COMMENT_FIELDS = (
    'id,description,user_id,lesson_id,upload_url,created_at,updated_at'
)
LEARNING_PATH_FIELDS = (
    'id,slug,title,description,summary,category,duration,level,featured,skills,position'
)
LESSON_TYPES = {'Video', 'Audio', 'Text', 'Pdf', 'PPT', 'Word'}
logger = logging.getLogger(__name__)
PROFILE_IMAGE_BUCKET = 'Profile_Images'
RESOURCE_BUCKET = 'Resources'
COURSE_THUMBNAIL_BUCKET = 'Course_Thumbnails'
ASSIGNMENT_SUBMISSIONS_BUCKET = 'Assignment_Submissions'
TUTOR_CV_BUCKET = 'Tutor_CVs'
TUTOR_CV_MAX_BYTES = 10 * 1024 * 1024
TUTOR_CV_SIGNED_URL_TTL = 300
PROFILE_IMAGE_TYPES = {
    '.jpg': 'image/jpeg',
    '.jpeg': 'image/jpeg',
    '.png': 'image/png',
    '.webp': 'image/webp',
}
RESOURCE_FILE_TYPES = {
    **PROFILE_IMAGE_TYPES,
    '.pdf': 'application/pdf',
    '.ppt': 'application/vnd.ms-powerpoint',
    '.pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
    '.mp3': 'audio/mpeg',
    '.mp4': 'video/mp4',
}
ASSIGNMENT_FILE_TYPES = {
    '.pdf': 'application/pdf',
    '.doc': 'application/msword',
    '.docx': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    '.ppt': 'application/vnd.ms-powerpoint',
    '.pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
    '.xls': 'application/vnd.ms-excel',
    '.xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    '.txt': 'text/plain',
    '.jpg': 'image/jpeg',
    '.jpeg': 'image/jpeg',
    '.png': 'image/png',
    '.zip': 'application/zip',
}
PROFILE_IMAGE_MAX_BYTES = 5 * 1024 * 1024
RESOURCE_MAX_BYTES = 100 * 1024 * 1024
RESOURCE_SIGNED_URL_TTL = 3600
PASSWORD_RESET_TIMEOUT_SECONDS = 15
PASSWORD_RESET_RETRY_STATUSES = {502, 503, 504}
CERTIFICATE_BRANDING_BUCKET = 'certificate-branding'
CERTIFICATE_BRANDING_FIELDS = (
    'company_slogan,logo_url,signature_url,signatory_name,signatory_title,updated_at'
)


def _client(request: HttpRequest):
    authorization = request.headers.get('Authorization')
    return get_supabase_client(_token(request) if authorization else None)


def _authenticated_client(request: HttpRequest):
    return get_supabase_client(_token(request))


def _all_rows(query, page_size: int = 1000) -> list[dict]:
    records = []
    start = 0
    while True:
        page = query.range(start, start + page_size - 1).execute().data
        records.extend(page)
        if len(page) < page_size:
            return records
        start += page_size


def _get_one(client, table: str, fields: str, **filters) -> dict | None:
    query = client.table(table).select(fields)
    for name, value in filters.items():
        query = query.eq(name, value)
    response = query.maybe_single().execute()
    return response.data if response is not None else None


def _course_for_module(client, module_id: str) -> str:
    row = _get_one(client, 'module', 'id,course_id', id=module_id)
    if not row:
        raise ApiProblem(404, 'Module not found.')
    return row['course_id']


def _course_for_lesson(client, lesson_id: str) -> tuple[str, str]:
    lesson = _get_one(client, 'lesson', 'id,module_id', id=lesson_id)
    if not lesson:
        raise ApiProblem(404, 'Lesson not found.')
    return _course_for_module(client, lesson['module_id']), lesson['module_id']


def _course_for_quiz(client, quiz_id: str) -> tuple[str, str]:
    quiz = _get_one(client, 'quizzes', 'id,lesson_id', id=quiz_id)
    if not quiz:
        raise ApiProblem(404, 'Quiz not found.')
    course_id, _ = _course_for_lesson(client, quiz['lesson_id'])
    return course_id, quiz['lesson_id']


def _course_for_assignment(client, assignment_id: str) -> tuple[str, str]:
    assignment = _get_one(client, 'assignment', 'id,module_id', id=assignment_id)
    if not assignment:
        raise ApiProblem(404, 'Assignment not found.')
    return _course_for_module(client, assignment['module_id']), assignment['module_id']


def _validate_assignment_lesson(client, module_id: str, lesson_id) -> str | None:
    if lesson_id is None:
        return None
    lesson_id = _uuid(lesson_id, 'lesson_id')
    lesson = _get_one(client, 'lesson', 'id,module_id', id=lesson_id)
    if not lesson or lesson.get('module_id') != module_id:
        raise ApiProblem(400, 'lesson_id must reference a lesson in the assignment module.')
    return lesson_id


def _require_course_staff(client, profile: dict, course_id: str) -> dict:
    role = str(profile.get('role', '')).strip().lower()
    if role not in {'tutor', 'admin'}:
        raise ApiProblem(403, 'You do not have permission to perform this action.')
    course = _get_one(client, 'course', 'id,instructor_id', id=course_id)
    if not course:
        raise ApiProblem(404, 'Course not found.')
    if role == 'tutor' and course.get('instructor_id') != profile['id']:
        raise ApiProblem(403, 'Tutors can only manage their own courses.')
    return course


def _require_enrollment(client, profile: dict, course_id: str) -> dict:
    response = (
        client.table('enrollment')
        .select('id,user_id,course_id,completed_at,expires_at,attempt_number,withdrawn_at')
        .eq('user_id', profile['id'])
        .eq('course_id', course_id)
        .order('attempt_number', desc=True)
        .limit(1)
        .maybe_single()
        .execute()
    )
    enrollment = response.data if response is not None else None
    if not enrollment:
        raise ApiProblem(403, 'Enrollment in this course is required.')
    if enrollment.get('withdrawn_at'):
        raise ApiProblem(403, 'This enrollment has been withdrawn.')
    if (
        not enrollment.get('completed_at')
        and _parse_datetime(enrollment['expires_at'], 'enrollment expires_at') <= timezone.now()
    ):
        raise ApiProblem(403, 'This enrollment has expired. Start a new attempt to continue.')
    return enrollment


def _require_course_learner(client, profile: dict, course_id: str) -> dict:
    role = str(profile.get('role', '')).strip().lower()
    if role == 'student':
        return _require_enrollment(client, profile, course_id)
    if role not in {'tutor', 'admin'}:
        raise ApiProblem(403, 'You do not have permission to perform this action.')

    course = _get_one(client, 'course', 'id,instructor_id,status', id=course_id)
    if not course:
        raise ApiProblem(404, 'Course not found.')
    if role == 'tutor' and course.get('instructor_id') == profile['id']:
        raise ApiProblem(403, 'Tutors can only learn in courses taught by other tutors.')
    if course.get('status') != 'Published':
        raise ApiProblem(403, 'Learners can only enroll in published courses.')
    return _require_enrollment(client, profile, course_id)


def _require_course_learner_or_staff(client, profile: dict, course_id: str) -> bool:
    role = str(profile.get('role', '')).strip().lower()
    if role == 'student':
        _require_course_learner(client, profile, course_id)
        return True
    if role == 'tutor':
        course = _get_one(client, 'course', 'id,instructor_id,status', id=course_id)
        if not course:
            raise ApiProblem(404, 'Course not found.')
        if course.get('instructor_id') != profile['id']:
            _require_course_learner(client, profile, course_id)
            return True
        _require_course_staff(client, profile, course_id)
        return False
    if role == 'admin':
        _require_course_staff(client, profile, course_id)
        return False
    raise ApiProblem(403, 'You do not have permission to perform this action.')


def _require_course_participant(client, profile: dict, course_id: str) -> dict:
    role = str(profile.get('role', '')).strip().lower()
    if role == 'student':
        return _require_enrollment(client, profile, course_id)
    if role == 'admin':
        return _require_course_staff(client, profile, course_id)
    if role != 'tutor':
        raise ApiProblem(403, 'You do not have permission to perform this action.')

    course = _get_one(client, 'course', 'id,instructor_id,status', id=course_id)
    if not course:
        raise ApiProblem(404, 'Course not found.')
    if course.get('instructor_id') != profile['id'] and course.get('status') != 'Published':
        raise ApiProblem(403, 'Tutors can only learn from published courses they do not own.')
    return course


def _authorize_course_read(client, request: HttpRequest, course_id: str) -> dict | None:
    if not request.headers.get('Authorization'):
        return None
    client, profile = _authenticated_user(request)
    _require_course_participant(client, profile, course_id)
    return profile


def _insert(client, table: str, record: dict, fields: str) -> dict:
    row = {'id': str(uuid4()), **record}
    result = client.table(table).insert(row).select(fields).execute().data
    if not result:
        raise ApiProblem(502, 'The database did not return the created record.')
    return result[0]


def _update(client, table: str, record_id: str, values: dict, fields: str) -> dict:
    result = (
        client.table(table)
        .update(values)
        .eq('id', record_id)
        .select(fields)
        .execute()
        .data
    )
    if not result:
        raise ApiProblem(404, 'Record not found or you do not have permission to update it.')
    return result[0]


def _delete(client, table: str, record_id: str):
    result = (
        client.table(table)
        .delete()
        .eq('id', record_id)
        .select('id')
        .execute()
        .data
    )
    if not result:
        raise ApiProblem(404, 'Record not found or you do not have permission to delete it.')


def _allowed(payload: dict, allowed: set[str], label: str) -> dict:
    unexpected = set(payload) - allowed
    if unexpected:
        raise ApiProblem(400, f'Unsupported {label} fields: {", ".join(sorted(unexpected))}.')
    return payload


def _text(payload: dict, field: str, *, required: bool = False, allow_empty: bool = False):
    if field not in payload:
        if required:
            raise ApiProblem(400, f'{field} is required.')
        return
    value = payload[field]
    if not isinstance(value, str) or (not allow_empty and not value.strip()):
        raise ApiProblem(400, f'{field} must be a non-empty string.')


def _integer(
    payload: dict,
    field: str,
    *,
    minimum: int = 0,
    maximum: int | None = None,
    required: bool = False,
):
    if field not in payload:
        if required:
            raise ApiProblem(400, f'{field} is required.')
        return
    value = payload[field]
    if (
        not isinstance(value, int)
        or isinstance(value, bool)
        or value < minimum
        or (maximum is not None and value > maximum)
    ):
        if maximum is not None:
            raise ApiProblem(400, f'{field} must be an integer between {minimum} and {maximum}.')
        raise ApiProblem(400, f'{field} must be an integer greater than or equal to {minimum}.')


def _body_string(payload: dict, field: str) -> str:
    _text(payload, field, required=True)
    return payload[field].strip()


def _upload_details(
    request: HttpRequest,
    allowed_types: dict[str, str],
    maximum_size: int,
    label: str,
) -> tuple[UploadedFile, str, str]:
    uploaded_file = request.FILES.get('file')
    if uploaded_file is None:
        raise ApiProblem(400, 'A file is required in the "file" field.')
    extension = Path(uploaded_file.name).suffix.lower()
    content_type = allowed_types.get(extension)
    if content_type is None:
        raise ApiProblem(415, f'Unsupported {label} file type.')
    if uploaded_file.size == 0:
        raise ApiProblem(400, 'The uploaded file is empty.')
    if uploaded_file.size > maximum_size:
        raise ApiProblem(413, f'{label} files must not exceed {maximum_size // (1024 * 1024)} MB.')
    return uploaded_file, extension, content_type


def _image_signature_matches(uploaded_file: UploadedFile, content_type: str) -> bool:
    uploaded_file.seek(0)
    header = uploaded_file.read(12)
    uploaded_file.seek(0)
    if content_type == 'image/jpeg':
        return header.startswith(b'\xff\xd8\xff')
    if content_type == 'image/png':
        return header.startswith(b'\x89PNG\r\n\x1a\n')
    if content_type == 'image/webp':
        return header.startswith(b'RIFF') and header[8:12] == b'WEBP'
    return False


def _pdf_signature_matches(uploaded_file: UploadedFile) -> bool:
    uploaded_file.seek(0)
    header = uploaded_file.read(5)
    uploaded_file.seek(0)
    return header == b'%PDF-'


def _certificate_branding_payload(payload: dict) -> dict:
    payload = _allowed(
        payload,
        {'company_slogan', 'signatory_name', 'signatory_title'},
        'certificate branding',
    )
    limits = {
        'company_slogan': 120,
        'signatory_name': 100,
        'signatory_title': 100,
    }
    result = {}
    for field, maximum in limits.items():
        if field in payload:
            _text(payload, field, allow_empty=True)
            value = payload[field].strip()
            if len(value) > maximum:
                raise ApiProblem(400, f'{field} must not exceed {maximum} characters.')
            result[field] = value
    if not result:
        raise ApiProblem(400, 'At least one certificate branding field is required.')
    return result


def _upload_payload(uploaded_file: UploadedFile) -> bytes | str:
    if isinstance(uploaded_file, TemporaryUploadedFile):
        return uploaded_file.temporary_file_path()
    uploaded_file.seek(0)
    return uploaded_file.read()


def _upload_to_storage(
    client,
    bucket_name: str,
    path: str,
    uploaded_file: UploadedFile,
    content_type: str,
):
    return client.storage.from_(bucket_name).upload(
        path,
        _upload_payload(uploaded_file),
        {'content-type': content_type},
    )


def _resource_signed_url(client, path: str) -> str:
    result = client.storage.from_(RESOURCE_BUCKET).create_signed_url(
        path,
        RESOURCE_SIGNED_URL_TTL,
    )
    signed_url = result.get('signedURL')
    if not signed_url:
        raise ApiProblem(502, 'Supabase Storage did not return a signed URL.')
    return signed_url


def _assignment_submission_signed_url(client, path: str) -> str:
    result = client.storage.from_(ASSIGNMENT_SUBMISSIONS_BUCKET).create_signed_url(
        path,
        RESOURCE_SIGNED_URL_TTL,
    )
    signed_url = result.get('signedURL')
    if not signed_url:
        raise ApiProblem(502, 'Supabase Storage did not return a signed URL.')
    return signed_url


def _remove_storage_object(client, bucket_name: str, path: str):
    try:
        client.storage.from_(bucket_name).remove([path])
    except StorageApiError:
        logger.exception('Could not remove an incomplete Supabase Storage upload.')


def _validate_category_parent(client, parent_id, category_id: str | None = None):
    if parent_id is None:
        return None
    parent_id = _uuid(parent_id, 'parent_id')
    if category_id and parent_id == category_id:
        raise ApiProblem(400, 'A category cannot be its own parent.')
    parent = _get_one(client, 'categories', 'id,parent_id', id=parent_id)
    if not parent or parent.get('parent_id') is not None:
        raise ApiProblem(400, 'parent_id must reference a top-level category.')
    if category_id and client.table('categories').select('id').eq(
        'parent_id', category_id
    ).limit(1).execute().data:
        raise ApiProblem(400, 'A category with subcategories cannot become a subcategory.')
    return parent_id


@api_errors
@api_methods('GET', 'POST')
def categories(request: HttpRequest):
    if request.method == 'GET':
        rows = _all_rows(_client(request).table('categories').select(
            'id,name,slug,description,parent_id,created_at,updated_at'
        ).order('name'))
        return JsonResponse({'results': rows})

    client, profile = _authenticated_user(request)
    _require_role(profile, 'admin')
    payload = _allowed(
        _json_body(request), {'name', 'slug', 'description', 'parent_id'}, 'category'
    )
    for field in ('name', 'slug'):
        _text(payload, field, required=True)
    _text(payload, 'description', allow_empty=True)
    record = {
        'name': payload['name'].strip(),
        'slug': payload['slug'].strip(),
        'description': payload.get('description', ''),
        'parent_id': _validate_category_parent(client, payload.get('parent_id')),
    }
    return JsonResponse({
        'category': _insert(
            client,
            'categories',
            record,
            'id,name,slug,description,parent_id,created_at,updated_at',
        ),
    }, status=201)


@api_errors
@api_methods('POST')
def upload_profile_image(request: HttpRequest):
    client, profile = _authenticated_user(request)
    uploaded_file, extension, content_type = _upload_details(
        request,
        PROFILE_IMAGE_TYPES,
        PROFILE_IMAGE_MAX_BYTES,
        'Profile image',
    )
    path = f'{profile["id"]}/{uuid4().hex}{extension}'
    bucket = client.storage.from_(PROFILE_IMAGE_BUCKET)
    _upload_to_storage(client, PROFILE_IMAGE_BUCKET, path, uploaded_file, content_type)
    avatar_url = bucket.get_public_url(path)
    try:
        client.rpc('set_own_profile_avatar', {'p_avatar_url': avatar_url}).execute()
    except APIError:
        _remove_storage_object(client, PROFILE_IMAGE_BUCKET, path)
        raise
    return JsonResponse({'avatar': avatar_url, 'path': path}, status=201)


@api_errors
@api_methods('GET', 'POST', 'DELETE')
def tutor_cv(request: HttpRequest):
    client, profile = _authenticated_user(request)
    _require_role(profile, 'tutor', 'admin')

    tutor_id = profile['id']
    if str(profile.get('role', '')).strip().lower() == 'admin':
        requested_tutor_id = request.GET.get('tutor_id', '').strip()
        if request.method != 'GET' or not requested_tutor_id:
            raise ApiProblem(403, 'Only tutors can upload or remove their own CV.')
        tutor_id = requested_tutor_id
        tutor_id = str(_uuid(tutor_id, 'tutor_id'))
    elif request.GET.get('tutor_id'):
        raise ApiProblem(403, 'Tutors can only access their own CV.')

    tutor = (
        client.table('users')
        .select('id,role,cv_url')
        .eq('id', tutor_id)
        .limit(1)
        .execute()
        .data
    )
    if not tutor:
        raise ApiProblem(404, 'Tutor profile not found.')
    tutor_profile = tutor[0]
    if str(tutor_profile.get('role', '')).strip().lower() != 'tutor':
        raise ApiProblem(404, 'Tutor profile not found.')

    cv_reference = tutor_profile.get('cv_url')

    if request.method == 'GET':
        if not cv_reference:
            return JsonResponse({'cv': None, 'accessible': False})
        if cv_reference.startswith('https://'):
            parsed = urlsplit(cv_reference)
            if parsed.username or parsed.password or parsed.query or parsed.fragment:
                raise ApiProblem(404, 'The tutor CV is unavailable.')
            return JsonResponse({
                'cv_url': cv_reference,
                'download_url': cv_reference,
                'expires_in': None,
            })

        if not re.fullmatch(
            rf'{re.escape(tutor_id)}/[0-9a-f]{{32}}\.pdf',
            cv_reference,
        ):
            raise ApiProblem(404, 'The tutor CV is unavailable.')
        result = client.storage.from_(TUTOR_CV_BUCKET).create_signed_url(
            cv_reference,
            TUTOR_CV_SIGNED_URL_TTL,
        )
        signed_url = result.get('signedURL')
        if not signed_url:
            raise ApiProblem(502, 'Supabase Storage did not return a signed CV URL.')
        return JsonResponse({
            'download_url': signed_url,
            'expires_in': TUTOR_CV_SIGNED_URL_TTL,
        })

    if request.method == 'DELETE':
        try:
            client.rpc(
                'set_own_tutor_cv',
                {'p_cv_reference': None},
            ).execute()
        except APIError:
            raise
        if cv_reference and not cv_reference.startswith('https://'):
            _remove_storage_object(client, TUTOR_CV_BUCKET, cv_reference)
        return JsonResponse({'removed': True})

    uploaded_file, extension, content_type = _upload_details(
        request,
        {'.pdf': 'application/pdf'},
        TUTOR_CV_MAX_BYTES,
        'Tutor CV',
    )
    if not _pdf_signature_matches(uploaded_file):
        raise ApiProblem(415, 'The uploaded CV content does not match a PDF file.')

    path = f'{profile["id"]}/{uuid4().hex}{extension}'
    _upload_to_storage(client, TUTOR_CV_BUCKET, path, uploaded_file, content_type)
    try:
        client.rpc(
            'set_own_tutor_cv',
            {'p_cv_reference': path},
        ).execute()
    except APIError:
        _remove_storage_object(client, TUTOR_CV_BUCKET, path)
        raise

    if cv_reference and not cv_reference.startswith('https://'):
        if re.fullmatch(rf'{re.escape(profile["id"])}/[0-9a-f]{{32}}\.pdf', cv_reference):
            _remove_storage_object(client, TUTOR_CV_BUCKET, cv_reference)

    return JsonResponse({
        'cv': {
            'path': path,
            'visibility': 'Private - only the tutor and authorized administrators',
        },
        'replaced': bool(cv_reference),
    }, status=201)


@api_errors
@api_methods('POST')
def module_resources(request: HttpRequest, module_id: str):
    module_id = _uuid(module_id, 'module_id')
    client, profile = _authenticated_user(request)
    course_id = _course_for_module(client, module_id)
    _require_course_staff(client, profile, course_id)
    uploaded_file, extension, content_type = _upload_details(
        request,
        RESOURCE_FILE_TYPES,
        RESOURCE_MAX_BYTES,
        'Resource',
    )
    path = f'{course_id}/{module_id}/{uuid4().hex}{extension}'
    _upload_to_storage(client, RESOURCE_BUCKET, path, uploaded_file, content_type)
    try:
        signed_url = _resource_signed_url(client, path)
    except StorageApiError:
        _remove_storage_object(client, RESOURCE_BUCKET, path)
        raise
    return JsonResponse({
        'path': path,
        'signed_url': signed_url,
        'expires_in': RESOURCE_SIGNED_URL_TTL,
    }, status=201)


@api_errors
@api_methods('POST')
def course_thumbnail(request: HttpRequest, course_id: str):
    course_id = _uuid(course_id, 'course_id')
    client, profile = _authenticated_user(request)
    _require_course_staff(client, profile, course_id)
    uploaded_file, extension, content_type = _upload_details(
        request,
        PROFILE_IMAGE_TYPES,
        PROFILE_IMAGE_MAX_BYTES,
        'Course thumbnail',
    )
    path = f'{course_id}/{uuid4().hex}{extension}'
    _upload_to_storage(
        client,
        COURSE_THUMBNAIL_BUCKET,
        path,
        uploaded_file,
        content_type,
    )
    thumbnail_url = client.storage.from_(COURSE_THUMBNAIL_BUCKET).get_public_url(path)
    try:
        response = (
            client.table('course')
            .update({
                'thumbnail_url': thumbnail_url,
                'updated_at': timezone.now().isoformat(),
            })
            .eq('id', course_id)
            .select(COURSE_FIELDS)
            .execute()
        )
    except APIError:
        _remove_storage_object(client, COURSE_THUMBNAIL_BUCKET, path)
        raise
    if not response.data:
        _remove_storage_object(client, COURSE_THUMBNAIL_BUCKET, path)
        raise ApiProblem(404, 'Course not found or you do not have permission to update it.')
    return JsonResponse({'course': response.data[0]}, status=200)


@api_errors
@api_methods('POST')
def module_resource_signed_url(request: HttpRequest, module_id: str):
    module_id = _uuid(module_id, 'module_id')
    client, profile = _authenticated_user(request)
    course_id = _course_for_module(client, module_id)
    _require_course_participant(client, profile, course_id)

    payload = _allowed(_json_body(request), {'path'}, 'resource')
    path = _body_string(payload, 'path')
    prefix = f'{course_id}/{module_id}/'
    filename = path.removeprefix(prefix) if path.startswith(prefix) else ''
    if (
        re.fullmatch(r'[0-9a-f]{32}\.[a-z0-9]+', filename) is None
        or Path(filename).suffix.lower() not in RESOURCE_FILE_TYPES
    ):
        raise ApiProblem(400, 'path must identify a resource uploaded for this module.')

    signed_url = _resource_signed_url(client, path)
    return JsonResponse({
        'signed_url': signed_url,
        'expires_in': RESOURCE_SIGNED_URL_TTL,
    })


@api_errors
@api_methods('PATCH', 'DELETE')
def category_detail(request: HttpRequest, category_id: str):
    category_id = _uuid(category_id, 'category_id')
    client, profile = _authenticated_user(request)
    _require_role(profile, 'admin')
    if request.method == 'DELETE':
        _delete(client, 'categories', category_id)
        return JsonResponse({'deleted': True})
    payload = _allowed(
        _json_body(request), {'name', 'slug', 'description', 'parent_id'}, 'category'
    )
    if not payload:
        raise ApiProblem(400, 'Provide at least one category field to update.')
    for field in ('name', 'slug'):
        _text(payload, field)
        if field in payload:
            payload[field] = payload[field].strip()
    _text(payload, 'description', allow_empty=True)
    if 'parent_id' in payload:
        payload['parent_id'] = _validate_category_parent(
            client, payload['parent_id'], category_id
        )
    return JsonResponse({
        'category': _update(
            client,
            'categories',
            category_id,
            payload,
            'id,name,slug,description,parent_id,created_at,updated_at',
        ),
    })


@api_errors
@api_methods('GET')
def learning_paths(request: HttpRequest, slug: str | None = None):
    client = _client(request)
    query = (
        client.table('learning_paths')
        .select(LEARNING_PATH_FIELDS)
        .eq('is_published', True)
    )
    if slug is not None:
        if re.fullmatch(r'[a-z0-9]+(?:-[a-z0-9]+)*', slug) is None:
            raise ApiProblem(404, 'Learning path not found.')
        path_rows = query.eq('slug', slug).limit(1).execute().data
        if not path_rows:
            raise ApiProblem(404, 'Learning path not found.')
    else:
        path_rows = _all_rows(query.order('featured', desc=True).order('position'))
        if not path_rows:
            return JsonResponse({'results': []})

    path_ids = [row['id'] for row in path_rows]
    path_courses = _all_rows(
        client.table('learning_path_courses')
        .select('learning_path_id,course_id,position')
        .in_('learning_path_id', path_ids)
        .order('position')
    )
    course_ids = list({row['course_id'] for row in path_courses})
    courses = (
        client.table('course')
        .select('id,title,slug,summary,level')
        .in_('id', course_ids)
        .eq('status', 'Published')
        .execute()
        .data
        if course_ids else []
    )
    courses_by_id = {row['id']: row for row in courses}
    courses_by_path = {path_id: [] for path_id in path_ids}
    for relation in path_courses:
        course = courses_by_id.get(relation['course_id'])
        if course is not None:
            courses_by_path[relation['learning_path_id']].append(course)

    results = [
        {
            **row,
            'courses': courses_by_path[row['id']],
            'course_count': len(courses_by_path[row['id']]),
        }
        for row in path_rows
    ]
    return JsonResponse({'path': results[0]} if slug is not None else {'results': results})


@api_errors
@api_methods('GET', 'POST')
def course_modules(request: HttpRequest, course_id: str):
    course_id = _uuid(course_id, 'course_id')
    client = _client(request)
    if request.method == 'GET':
        _authorize_course_read(client, request, course_id)
        rows = _all_rows(
            client.table('module')
            .select(MODULE_FIELDS)
            .eq('course_id', course_id)
            .order('position')
            .limit(100)
        )
        module_ids = [row['id'] for row in rows if row.get('id')]
        lessons_by_module: dict[str, list[dict]] = {module_id: [] for module_id in module_ids}
        if module_ids:
            lesson_rows = _all_rows(
                client.table('lesson')
                .select(LESSON_FIELDS)
                .in_('module_id', module_ids)
                .order('position')
            )
            for lesson in lesson_rows:
                module_id = str(lesson.get('module_id', ''))
                if module_id in lessons_by_module:
                    lessons_by_module[module_id].append(lesson)
        rows = [
            {**row, 'lessons': lessons_by_module.get(str(row.get('id', '')), [])}
            for row in rows
        ]
        return JsonResponse({'results': rows})

    client, profile = _authenticated_user(request)
    _require_course_staff(client, profile, course_id)
    payload = _allowed(_json_body(request), {'title', 'description', 'position'}, 'module')
    _text(payload, 'title', required=True)
    _text(payload, 'description', allow_empty=True)
    _integer(payload, 'position', required=True)
    record = {
        'course_id': course_id,
        'title': payload['title'].strip(),
        'description': payload.get('description', ''),
        'position': payload['position'],
    }
    return JsonResponse({'module': _insert(client, 'module', record, MODULE_FIELDS)}, status=201)


@api_errors
@api_methods('GET', 'PATCH', 'DELETE')
def module_detail(request: HttpRequest, module_id: str):
    module_id = _uuid(module_id, 'module_id')
    client = _client(request)
    course_id = _course_for_module(client, module_id)
    if request.method == 'GET':
        _authorize_course_read(client, request, course_id)
        return JsonResponse({'module': _get_one(client, 'module', MODULE_FIELDS, id=module_id)})
    client, profile = _authenticated_user(request)
    _require_course_staff(client, profile, course_id)
    if request.method == 'DELETE':
        _delete(client, 'module', module_id)
        return JsonResponse({'deleted': True})
    payload = _allowed(_json_body(request), {'title', 'description', 'position'}, 'module')
    if not payload:
        raise ApiProblem(400, 'Provide at least one module field to update.')
    _text(payload, 'title')
    _text(payload, 'description', allow_empty=True)
    _integer(payload, 'position')
    return JsonResponse({'module': _update(client, 'module', module_id, payload, MODULE_FIELDS)})


@api_errors
@api_methods('GET', 'POST')
def module_lessons(request: HttpRequest, module_id: str):
    module_id = _uuid(module_id, 'module_id')
    client = _client(request)
    course_id = _course_for_module(client, module_id)
    if request.method == 'GET':
        _authorize_course_read(client, request, course_id)
        rows = _all_rows(
            client.table('lesson')
            .select(LESSON_FIELDS)
            .eq('module_id', module_id)
            .order('position')
            .limit(200)
        )
        return JsonResponse({'results': rows})
    client, profile = _authenticated_user(request)
    _require_course_staff(client, profile, course_id)
    payload = _allowed(
        _json_body(request),
        {
            'title', 'position', 'type', 'notes', 'content_url', 'xp_value',
            'comments_enabled', 'module_id',
        },
        'lesson',
    )
    for field in ('title', 'type'):
        _text(payload, field, required=True)
    if payload['type'] not in LESSON_TYPES:
        raise ApiProblem(400, 'type must be Video, Audio, Text, Pdf, PPT, or Word.')
    _integer(payload, 'position', required=True)
    _integer(payload, 'xp_value')
    comments_enabled = payload.get('comments_enabled', False)
    if not isinstance(comments_enabled, bool):
        raise ApiProblem(400, 'comments_enabled must be a boolean.')
    notes = payload.get('notes', {})
    if not isinstance(notes, dict):
        raise ApiProblem(400, 'notes must be a JSON object.')
    content_url = payload.get('content_url')
    if content_url is not None and (not isinstance(content_url, str) or len(content_url) > 2048):
        raise ApiProblem(400, 'content_url must be a string of at most 2048 characters or null.')
    record = {
        'title': payload['title'].strip(),
        'position': payload['position'],
        'type': payload['type'],
        'notes': notes,
        'module_id': module_id,
        'content_url': content_url,
        'xp_value': payload.get('xp_value', 0),
        'comments_enabled': comments_enabled,
    }
    return JsonResponse({'lesson': _insert(client, 'lesson', record, LESSON_FIELDS)}, status=201)


@api_errors
@api_methods('GET', 'PATCH', 'DELETE')
def lesson_detail(request: HttpRequest, lesson_id: str):
    lesson_id = _uuid(lesson_id, 'lesson_id')
    client = _client(request)
    course_id, _ = _course_for_lesson(client, lesson_id)
    if request.method == 'GET':
        _authorize_course_read(client, request, course_id)
        return JsonResponse({'lesson': _get_one(client, 'lesson', LESSON_FIELDS, id=lesson_id)})
    client, profile = _authenticated_user(request)
    _require_course_staff(client, profile, course_id)
    if request.method == 'DELETE':
        _delete(client, 'lesson', lesson_id)
        return JsonResponse({'deleted': True})
    payload = _allowed(
        _json_body(request),
        {
            'title', 'position', 'type', 'notes', 'content_url', 'xp_value',
            'comments_enabled',
        },
        'lesson',
    )
    if not payload:
        raise ApiProblem(400, 'Provide at least one lesson field to update.')
    _text(payload, 'title')
    _integer(payload, 'position')
    _integer(payload, 'xp_value')
    if 'comments_enabled' in payload and not isinstance(payload['comments_enabled'], bool):
        raise ApiProblem(400, 'comments_enabled must be a boolean.')
    if 'module_id' in payload:
        payload['module_id'] = _uuid(payload['module_id'], 'module_id')
        target_course_id = _course_for_module(client, payload['module_id'])
        if target_course_id != course_id:
            raise ApiProblem(400, 'The target module must belong to the same course.')
    if 'type' in payload:
        _text(payload, 'type')
        if payload['type'] not in LESSON_TYPES:
            raise ApiProblem(400, 'type must be Video, Audio, Text, Pdf, PPT, or Word.')
    if 'notes' in payload and not isinstance(payload['notes'], dict):
        raise ApiProblem(400, 'notes must be a JSON object.')
    if payload.get('content_url') is not None and (
        not isinstance(payload['content_url'], str) or len(payload['content_url']) > 2048
    ):
        raise ApiProblem(400, 'content_url must be a string of at most 2048 characters or null.')
    if 'title' in payload:
        payload['title'] = payload['title'].strip()
    return JsonResponse({'lesson': _update(client, 'lesson', lesson_id, payload, LESSON_FIELDS)})


@api_errors
@api_methods('POST')
def complete_lesson(request: HttpRequest, lesson_id: str):
    lesson_id = _uuid(lesson_id, 'lesson_id')
    client = _authenticated_client(request)
    payload = _json_body(request) if request.body else {}
    if payload:
        raise ApiProblem(400, 'No request fields are accepted for lesson completion.')
    progress = client.rpc('complete_lms_lesson', {'p_lesson_id': lesson_id}).execute().data
    return JsonResponse({'progress': progress})


@api_errors
@api_methods('GET')
def lesson_progress(request: HttpRequest):
    client, profile = _authenticated_user(request)
    _require_role(profile, 'student', 'tutor', 'admin')
    course_id = request.GET.get('course_id')
    lesson_ids = None
    if course_id:
        course_id = _uuid(course_id, 'course_id')
        modules = _all_rows(
            client.table('module')
            .select('id')
            .eq('course_id', course_id)
            .limit(1000)
        )
        module_ids = [module['id'] for module in modules]
        if not module_ids:
            return JsonResponse({'results': []})
        lessons = _all_rows(
            client.table('lesson')
            .select('id')
            .in_('module_id', module_ids)
            .limit(10000)
        )
        lesson_ids = [lesson['id'] for lesson in lessons]
        if not lesson_ids:
            return JsonResponse({'results': []})
    query = (
        client.table('lesson_progress')
        .select('id,user_id,lesson_id,completed_at')
        .eq('user_id', profile['id'])
        .order('completed_at', desc=True)
        .limit(10000)
    )
    if lesson_ids is not None:
        query = query.in_('lesson_id', lesson_ids)
    return JsonResponse({'results': _all_rows(query)})


@api_errors
@api_methods('PATCH')
def enrollment_weekly_task_progress(
    request: HttpRequest,
    enrollment_id: str,
    task_id: str,
):
    enrollment_id = _uuid(enrollment_id, 'enrollment_id')
    task_id = _uuid(task_id, 'task_id')
    client, profile = _authenticated_user(request)
    enrollment = _get_one(
        client,
        'enrollment',
        'id,user_id,course_id',
        id=enrollment_id,
        user_id=profile['id'],
    )
    if not enrollment:
        raise ApiProblem(404, 'Enrollment not found.')
    _require_course_learner(client, profile, enrollment['course_id'])
    payload = _json_body(request)
    if set(payload) != {'completed'} or not isinstance(payload['completed'], bool):
        raise ApiProblem(400, 'Provide only completed as a boolean.')
    result = client.rpc(
        'set_lms_weekly_task_progress',
        {
            'p_enrollment_id': enrollment_id,
            'p_task_id': task_id,
            'p_completed': payload['completed'],
        },
    ).execute().data
    return JsonResponse({'task_progress': result})


@api_errors
@api_methods('GET', 'POST')
def lesson_quizzes(request: HttpRequest, lesson_id: str):
    lesson_id = _uuid(lesson_id, 'lesson_id')
    client = _client(request)
    course_id, _ = _course_for_lesson(client, lesson_id)
    if request.method == 'GET':
        _authorize_course_read(client, request, course_id)
        rows = _all_rows(
            client.table('quizzes')
            .select(QUIZ_FIELDS)
            .eq('lesson_id', lesson_id)
            .order('created_at')
            .limit(100)
        )
        return JsonResponse({'results': rows})
    client, profile = _authenticated_user(request)
    _require_course_staff(client, profile, course_id)
    payload = _allowed(
        _json_body(request),
        {'title', 'objectives', 'xp_value', 'duration_minutes'},
        'quiz',
    )
    _text(payload, 'objectives', allow_empty=True)
    if 'title' in payload:
        _text(payload, 'title', required=True)
    _integer(payload, 'xp_value')
    _integer(payload, 'duration_minutes', minimum=1)
    if payload.get('duration_minutes', 10) > 240:
        raise ApiProblem(400, 'duration_minutes must not exceed 240.')
    quiz = _insert(
        client,
        'quizzes',
        {
            'title': (
                payload.get('title')
                or payload.get('objectives', '').strip()
                or 'Course quiz'
            ).strip(),
            'objectives': payload.get('objectives', '').strip(),
            'lesson_id': lesson_id,
            'xp_value': payload.get('xp_value', 0),
            'duration_minutes': payload.get('duration_minutes', 10),
        },
        QUIZ_FIELDS,
    )
    return JsonResponse({'quiz': quiz}, status=201)


@api_errors
@api_methods('GET', 'PATCH', 'DELETE')
def quiz_detail(request: HttpRequest, quiz_id: str):
    quiz_id = _uuid(quiz_id, 'quiz_id')
    client = _client(request)
    course_id, _ = _course_for_quiz(client, quiz_id)
    if request.method == 'GET':
        _authorize_course_read(client, request, course_id)
        return JsonResponse({'quiz': _get_one(client, 'quizzes', QUIZ_FIELDS, id=quiz_id)})
    client, profile = _authenticated_user(request)
    _require_course_staff(client, profile, course_id)
    if request.method == 'DELETE':
        _delete(client, 'quizzes', quiz_id)
        return JsonResponse({'deleted': True})
    payload = _allowed(
        _json_body(request),
        {'title', 'objectives', 'xp_value', 'duration_minutes'},
        'quiz',
    )
    if not payload:
        raise ApiProblem(400, 'Provide at least one quiz field to update.')
    _text(payload, 'title')
    _text(payload, 'objectives', allow_empty=True)
    _integer(payload, 'xp_value')
    _integer(payload, 'duration_minutes', minimum=1)
    if payload.get('duration_minutes', 1) > 240:
        raise ApiProblem(400, 'duration_minutes must not exceed 240.')
    if 'title' in payload:
        payload['title'] = payload['title'].strip()
    if 'objectives' in payload:
        payload['objectives'] = payload['objectives'].strip()
    return JsonResponse({'quiz': _update(client, 'quizzes', quiz_id, payload, QUIZ_FIELDS)})


@api_errors
@api_methods('GET', 'POST')
def quiz_questions(request: HttpRequest, quiz_id: str):
    quiz_id = _uuid(quiz_id, 'quiz_id')
    client = _client(request)
    course_id, _ = _course_for_quiz(client, quiz_id)
    if request.method == 'GET':
        _authorize_course_read(client, request, course_id)
        questions = client.rpc(
            'get_lms_quiz_questions',
            {'p_quiz_id': quiz_id},
            get=True,
        ).execute().data
        return JsonResponse({'results': questions})
    client, profile = _authenticated_user(request)
    _require_course_staff(client, profile, course_id)
    payload = _allowed(_json_body(request), {'question', 'question_no'}, 'question')
    _text(payload, 'question', required=True)
    _integer(payload, 'question_no', minimum=1, required=True)
    question = _insert(
        client,
        'question',
        {
            'question': payload['question'].strip(),
            'question_no': payload['question_no'],
            'quizzes_id': quiz_id,
        },
        QUESTION_FIELDS,
    )
    return JsonResponse({'question': question}, status=201)


@api_errors
@api_methods('PATCH', 'DELETE')
def question_detail(request: HttpRequest, question_id: str):
    question_id = _uuid(question_id, 'question_id')
    client = _client(request)
    question = _get_one(client, 'question', QUESTION_FIELDS, id=question_id)
    if not question:
        raise ApiProblem(404, 'Question not found.')
    course_id, _ = _course_for_quiz(client, question['quizzes_id'])
    client, profile = _authenticated_user(request)
    _require_course_staff(client, profile, course_id)
    if request.method == 'DELETE':
        _delete(client, 'question', question_id)
        return JsonResponse({'deleted': True})
    payload = _allowed(_json_body(request), {'question', 'question_no'}, 'question')
    if not payload:
        raise ApiProblem(400, 'Provide at least one question field to update.')
    _text(payload, 'question')
    _integer(payload, 'question_no', minimum=1)
    if 'question' in payload:
        payload['question'] = payload['question'].strip()
    return JsonResponse({
        'question': _update(client, 'question', question_id, payload, QUESTION_FIELDS),
    })


@api_errors
@api_methods('PUT')
def question_options(request: HttpRequest, question_id: str):
    question_id = _uuid(question_id, 'question_id')
    client = _client(request)
    question = _get_one(client, 'question', QUESTION_FIELDS, id=question_id)
    if not question:
        raise ApiProblem(404, 'Question not found.')
    course_id, _ = _course_for_quiz(client, question['quizzes_id'])
    client, profile = _authenticated_user(request)
    _require_course_staff(client, profile, course_id)
    payload = _allowed(_json_body(request), {'answers', 'correct_answer'}, 'answer option')
    answers = payload.get('answers')
    if (
        not isinstance(answers, list)
        or not answers
        or any(not isinstance(answer, str) or not answer.strip() for answer in answers)
    ):
        raise ApiProblem(400, 'answers must be a non-empty list of non-empty strings.')
    correct_answer = _body_string(payload, 'correct_answer')
    if correct_answer not in answers:
        raise ApiProblem(400, 'correct_answer must match one of the answers.')
    result = client.rpc('save_lms_answer_options', {
        'p_question_id': question_id,
        'p_answers': answers,
        'p_correct_answer': correct_answer,
    }).execute().data
    return JsonResponse({'options': result})


@api_errors
@api_methods('GET', 'POST')
def quiz_attempts(request: HttpRequest, quiz_id: str):
    quiz_id = _uuid(quiz_id, 'quiz_id')
    client, profile = _authenticated_user(request)
    _require_role(profile, 'student', 'tutor', 'admin')
    course_id, _ = _course_for_quiz(client, quiz_id)
    is_learner = _require_course_learner_or_staff(client, profile, course_id)
    if request.method == 'GET':
        query = client.table('quiz_table').select(
            'id,user_id,score,is_passed,quiz_id,taken_at,total_qns,created_at,updated_at'
        ).eq('quiz_id', quiz_id).order('taken_at', desc=True).limit(200)
        if is_learner:
            query = query.eq('user_id', profile['id'])
        rows = _all_rows(query)
        if not is_learner and rows:
            user_ids = list({row['user_id'] for row in rows})
            users = (
                client.table('users')
                .select('id,first_name,second_name,email')
                .in_('id', user_ids)
                .execute()
                .data
            )
            users_by_id = {user['id']: user for user in users}
            rows = [
                {
                    **row,
                    'user_name': (
                        ' '.join(
                            part
                            for part in (
                                users_by_id.get(row['user_id'], {}).get('first_name'),
                                users_by_id.get(row['user_id'], {}).get('second_name'),
                            )
                            if part
                        ).strip()
                        or users_by_id.get(row['user_id'], {}).get('email')
                        or 'Unknown learner'
                    ),
                }
                for row in rows
            ]
        return JsonResponse({'results': rows})

    if not is_learner:
        if str(profile.get('role', '')).strip().lower() != 'admin':
            raise ApiProblem(403, 'Course staff cannot submit learner quiz attempts.')
        _require_course_learner(client, profile, course_id)
    payload = _allowed(
        _json_body(request),
        {'answers', 'attempt_session_id'},
        'quiz attempt',
    )
    answers = payload.get('answers')
    if not isinstance(answers, dict):
        raise ApiProblem(400, 'answers must be an object keyed by question UUID.')
    attempt_session_id = _uuid(payload.get('attempt_session_id'), 'attempt_session_id')
    normalized = {}
    for question_id, answer in answers.items():
        normalized[_uuid(question_id, 'question_id')] = _body_string({'answer': answer}, 'answer')
    result = client.rpc('submit_lms_quiz_attempt', {
        'p_quiz_id': quiz_id,
        'p_answers': normalized,
        'p_attempt_session_id': attempt_session_id,
    }).execute().data
    return JsonResponse({'attempt': result}, status=201)


@api_errors
@api_methods('POST')
def quiz_attempt_start(request: HttpRequest, quiz_id: str):
    quiz_id = _uuid(quiz_id, 'quiz_id')
    client, _ = _authenticated_user(request)
    attempt_session = client.rpc(
        'start_lms_quiz_attempt',
        {'p_quiz_id': quiz_id},
    ).execute().data
    return JsonResponse({'attempt_session': attempt_session}, status=201)


@api_errors
@api_methods('GET', 'POST')
def module_assignments(request: HttpRequest, module_id: str):
    module_id = _uuid(module_id, 'module_id')
    client = _client(request)
    course_id = _course_for_module(client, module_id)
    if request.method == 'GET':
        _authorize_course_read(client, request, course_id)
        rows = _all_rows(
            client.table('assignment')
            .select(ASSIGNMENT_FIELDS)
            .eq('module_id', module_id)
            .limit(100)
        )
        return JsonResponse({'results': rows})
    client, profile = _authenticated_user(request)
    _require_course_staff(client, profile, course_id)
    payload = _allowed(
        _json_body(request),
        {'title', 'questions', 'total_score', 'pass_mark', 'lesson_id'},
        'assignment',
    )
    if 'title' in payload:
        _text(payload, 'title', required=True)
    _text(payload, 'questions', required=True)
    if payload.get('total_score') is not None:
        _integer(payload, 'total_score')
    if payload.get('pass_mark') is not None:
        _integer(payload, 'pass_mark', maximum=100)
    record = {
        'title': payload.get('title', 'Assignment').strip(),
        'questions': payload['questions'].strip(),
        'module_id': module_id,
        'lesson_id': _validate_assignment_lesson(
            client,
            module_id,
            payload.get('lesson_id'),
        ),
        'total_score': payload.get('total_score'),
        'pass_mark': payload.get('pass_mark') if payload.get('pass_mark') is not None else 50,
    }
    return JsonResponse({
        'assignment': _insert(client, 'assignment', record, ASSIGNMENT_FIELDS),
    }, status=201)


@api_errors
@api_methods('GET', 'PATCH', 'DELETE')
def assignment_detail(request: HttpRequest, assignment_id: str):
    assignment_id = _uuid(assignment_id, 'assignment_id')
    client = _client(request)
    course_id, current_module_id = _course_for_assignment(client, assignment_id)
    if request.method == 'GET':
        _authorize_course_read(client, request, course_id)
        return JsonResponse({
            'assignment': _get_one(client, 'assignment', ASSIGNMENT_FIELDS, id=assignment_id),
        })
    client, profile = _authenticated_user(request)
    _require_course_staff(client, profile, course_id)
    if request.method == 'DELETE':
        _delete(client, 'assignment', assignment_id)
        return JsonResponse({'deleted': True})
    payload = _allowed(
        _json_body(request),
        {'title', 'questions', 'total_score', 'pass_mark', 'module_id', 'lesson_id'},
        'assignment',
    )
    if not payload:
        raise ApiProblem(400, 'Provide at least one assignment field to update.')
    _text(payload, 'title')
    _text(payload, 'questions')
    if payload.get('total_score') is not None:
        _integer(payload, 'total_score')
    if 'pass_mark' in payload:
        if payload['pass_mark'] is None:
            payload['pass_mark'] = 50
        else:
            _integer(payload, 'pass_mark', maximum=100)
    if 'title' in payload:
        payload['title'] = payload['title'].strip()
    if 'questions' in payload:
        payload['questions'] = payload['questions'].strip()
    target_module_id = current_module_id
    if 'module_id' in payload:
        target_module_id = _uuid(payload['module_id'], 'module_id')
        target_course_id = _course_for_module(client, target_module_id)
        if target_course_id != course_id:
            _require_course_staff(client, profile, target_course_id)
        payload['module_id'] = target_module_id
        if target_module_id != current_module_id and 'lesson_id' not in payload:
            payload['lesson_id'] = None
    if 'lesson_id' in payload:
        payload['lesson_id'] = _validate_assignment_lesson(
            client,
            target_module_id,
            payload['lesson_id'],
        )
    return JsonResponse({
        'assignment': _update(client, 'assignment', assignment_id, payload, ASSIGNMENT_FIELDS),
    })


@api_errors
@api_methods('GET', 'POST')
def assignment_submissions(request: HttpRequest, assignment_id: str):
    assignment_id = _uuid(assignment_id, 'assignment_id')
    client, profile = _authenticated_user(request)
    assignment = _get_one(client, 'assignment', ASSIGNMENT_FIELDS, id=assignment_id)
    if not assignment:
        raise ApiProblem(404, 'Assignment not found.')
    course_id = _course_for_module(client, assignment['module_id'])
    is_learner = _require_course_learner_or_staff(client, profile, course_id)
    if request.method == 'GET':
        query = (
            client.table('assignment_upload')
            .select(UPLOAD_FIELDS)
            .eq('assignment_id', assignment_id)
            .order('created_at', desc=True)
            .limit(200)
        )
        if is_learner:
            query = query.eq('user_id', profile['id'])
        rows = _all_rows(query)
        if not is_learner and rows:
            user_ids = list({row['user_id'] for row in rows})
            users = (
                client.table('users')
                .select('id,first_name,second_name,email')
                .in_('id', user_ids)
                .execute()
                .data
            )
            users_by_id = {user['id']: user for user in users}
            rows = [
                {
                    **row,
                    'user_name': (
                        ' '.join(
                            part
                            for part in (
                                users_by_id.get(row['user_id'], {}).get('first_name'),
                                users_by_id.get(row['user_id'], {}).get('second_name'),
                            )
                            if part
                        ).strip()
                        or users_by_id.get(row['user_id'], {}).get('email')
                        or 'Unknown learner'
                    ),
                }
                for row in rows
            ]
        return JsonResponse({'results': rows})
    if not is_learner:
        if str(profile.get('role', '')).strip().lower() != 'admin':
            raise ApiProblem(403, 'Course staff cannot submit learner assignments.')
        _require_course_learner(client, profile, course_id)
    uploaded_file = request.FILES.get('file')
    storage_path = None
    if uploaded_file is not None:
        uploaded_file, extension, content_type = _upload_details(
            request,
            ASSIGNMENT_FILE_TYPES,
            RESOURCE_MAX_BYTES,
            'Assignment submission',
        )
        storage_path = (
            f'{profile["id"]}/{assignment_id}/{uuid4().hex}{extension}'
        )
        _upload_to_storage(
            client,
            ASSIGNMENT_SUBMISSIONS_BUCKET,
            storage_path,
            uploaded_file,
            content_type,
        )
        upload_url = storage_path
    else:
        payload = _allowed(_json_body(request), {'upload_url'}, 'submission')
        upload_url = _body_string(payload, 'upload_url')
        if not upload_url.startswith('/') and not re.match(r'^https://', upload_url, re.I):
            raise ApiProblem(400, 'upload_url must be an HTTPS URL or a Supabase Storage path.')
        if re.match(r'^https://', upload_url, re.I):
            parsed = urlsplit(upload_url)
            if parsed.username or parsed.password or parsed.query or parsed.fragment:
                raise ApiProblem(400, 'upload_url must not contain credentials or URL fragments.')
            supabase_url = os.environ.get('SUPABASE_URL', '').strip()
            if supabase_url:
                supabase_host = urlsplit(supabase_url).hostname
                if parsed.hostname != supabase_host:
                    raise ApiProblem(400, 'upload_url must point to the configured Supabase project.')
    if len(upload_url) > 2048:
        if storage_path:
            _remove_storage_object(client, ASSIGNMENT_SUBMISSIONS_BUCKET, storage_path)
        raise ApiProblem(400, 'upload_url must be at most 2048 characters.')
    try:
        upload = _insert(
            client,
            'assignment_upload',
            {
                'upload_url': upload_url,
                'user_id': profile['id'],
                'module_id': assignment['module_id'],
                'assignment_id': assignment_id,
            },
            UPLOAD_FIELDS,
        )
    except APIError:
        if storage_path:
            _remove_storage_object(client, ASSIGNMENT_SUBMISSIONS_BUCKET, storage_path)
        raise
    return JsonResponse({'submission': upload}, status=201)


@api_errors
@api_methods('GET')
def assignment_submission_download(request: HttpRequest, submission_id: str):
    submission_id = _uuid(submission_id, 'submission_id')
    client, profile = _authenticated_user(request)
    upload = _get_one(client, 'assignment_upload', UPLOAD_FIELDS, id=submission_id)
    if not upload:
        raise ApiProblem(404, 'Submission not found.')
    course_id = _course_for_module(client, upload['module_id'])
    is_learner = _require_course_learner_or_staff(client, profile, course_id)
    if is_learner and upload['user_id'] != profile['id']:
        raise ApiProblem(403, 'You can only view your own assignment submissions.')

    path = upload['upload_url']
    if path.startswith('https://'):
        signed_url = path
        expires_in = None
    else:
        filename = path.removeprefix(
            f'{upload["user_id"]}/{upload.get("assignment_id")}/'
        )
        if (
            re.fullmatch(r'[0-9a-f]{32}\.[a-z0-9]+', filename) is None
            or Path(filename).suffix.lower() not in ASSIGNMENT_FILE_TYPES
        ):
            raise ApiProblem(400, 'The stored submission file path is invalid.')
        signed_url = _assignment_submission_signed_url(client, path)
        expires_in = RESOURCE_SIGNED_URL_TTL
    return JsonResponse({'download_url': signed_url, 'expires_in': expires_in})


@api_errors
@api_methods('PATCH')
def assignment_submission_detail(request: HttpRequest, submission_id: str):
    submission_id = _uuid(submission_id, 'submission_id')
    client, profile = _authenticated_user(request)
    _require_role(profile, 'tutor', 'admin')
    payload = _allowed(_json_body(request), {'score'}, 'submission review')
    _integer(payload, 'score', required=True)
    submission = client.rpc('grade_lms_assignment_submission', {
        'p_submission_id': submission_id,
        'p_score': payload.get('score'),
        'p_xp_value': None,
    }).execute().data
    return JsonResponse({'submission': submission})


@api_errors
@api_methods('GET', 'POST')
def course_forum(request: HttpRequest, course_id: str):
    course_id = _uuid(course_id, 'course_id')
    client = _client(request)
    if request.method == 'GET':
        _authorize_course_read(client, request, course_id)
        forum = _get_one(client, 'forums', 'id,course_id,created_at,updated_at', course_id=course_id)
        return JsonResponse({'forum': forum})
    client, profile = _authenticated_user(request)
    _require_course_staff(client, profile, course_id)
    if request.body and _json_body(request):
        raise ApiProblem(400, 'No request fields are accepted when creating a course forum.')
    forum = _insert(
        client,
        'forums',
        {'course_id': course_id},
        'id,course_id,created_at,updated_at',
    )
    return JsonResponse({'forum': forum}, status=201)


@api_errors
@api_methods('GET', 'POST')
def forum_discussions(request: HttpRequest, forum_id: str):
    forum_id = _uuid(forum_id, 'forum_id')
    client = _client(request)
    forum = _get_one(client, 'forums', 'id,course_id', id=forum_id)
    if not forum:
        raise ApiProblem(404, 'Forum not found.')
    if request.method == 'GET':
        _authorize_course_read(client, request, forum['course_id'])
        rows = _all_rows(
            client.table('discussions')
            .select(DISCUSSION_FIELDS)
            .eq('forum_id', forum_id)
            .order('created_at', desc=True)
            .limit(200)
        )
        return JsonResponse({'results': rows})
    client, profile = _authenticated_user(request)
    _require_course_participant(client, profile, forum['course_id'])
    payload = _allowed(_json_body(request), {'title'}, 'discussion')
    _text(payload, 'title', required=True)
    discussion = _insert(
        client,
        'discussions',
        {
            'title': payload['title'].strip(),
            'forum_id': forum_id,
            'profile_image': profile.get('avatar'),
            'created_by': profile['id'],
        },
        DISCUSSION_FIELDS,
    )
    return JsonResponse({'discussion': discussion}, status=201)


@api_errors
@api_methods('GET', 'PATCH', 'DELETE')
def discussion_detail(request: HttpRequest, discussion_id: str):
    discussion_id = _uuid(discussion_id, 'discussion_id')
    client = _client(request)
    discussion = _get_one(client, 'discussions', DISCUSSION_FIELDS, id=discussion_id)
    if not discussion:
        raise ApiProblem(404, 'Discussion not found.')
    forum = _get_one(client, 'forums', 'id,course_id', id=discussion['forum_id'])
    if not forum:
        raise ApiProblem(404, 'Discussion forum not found.')
    if request.method == 'GET':
        _authorize_course_read(client, request, forum['course_id'])
        return JsonResponse({'discussion': discussion})
    client, profile = _authenticated_user(request)
    role = str(profile.get('role', '')).strip().lower()
    is_staff = role == 'admin'
    if role == 'admin':
        _require_course_staff(client, profile, forum['course_id'])
    elif role == 'tutor':
        course = _require_course_participant(client, profile, forum['course_id'])
        is_staff = course.get('instructor_id') == profile['id']
    if not is_staff and discussion.get('created_by') != profile['id']:
        raise ApiProblem(403, 'Only the discussion author or course staff may change it.')
    if request.method == 'DELETE':
        _delete(client, 'discussions', discussion_id)
        return JsonResponse({'deleted': True})
    payload = _allowed(_json_body(request), {'title'}, 'discussion')
    if not payload:
        raise ApiProblem(400, 'Provide a title to update.')
    _text(payload, 'title', required=True)
    payload['title'] = payload['title'].strip()
    return JsonResponse({
        'discussion': _update(client, 'discussions', discussion_id, payload, DISCUSSION_FIELDS),
    })


@api_errors
@api_methods('GET', 'POST')
def discussion_posts(request: HttpRequest, discussion_id: str):
    discussion_id = _uuid(discussion_id, 'discussion_id')
    client = _client(request)
    discussion = _get_one(client, 'discussions', DISCUSSION_FIELDS, id=discussion_id)
    if not discussion:
        raise ApiProblem(404, 'Discussion not found.')
    forum = _get_one(client, 'forums', 'id,course_id', id=discussion['forum_id'])
    if not forum:
        raise ApiProblem(404, 'Discussion forum not found.')
    if request.method == 'GET':
        _authorize_course_read(client, request, forum['course_id'])
        rows = _all_rows(
            client.table('posts')
            .select(POST_FIELDS)
            .eq('discussion_id', discussion_id)
            .order('created_at')
            .limit(500)
        )
        return JsonResponse({'results': rows})
    client, profile = _authenticated_user(request)
    _require_course_participant(client, profile, forum['course_id'])
    payload = _allowed(_json_body(request), {'body', 'parent_id'}, 'post')
    _text(payload, 'body', required=True)
    parent_id = payload.get('parent_id')
    if parent_id is not None:
        parent_id = _uuid(parent_id, 'parent_id')
        parent = _get_one(client, 'posts', POST_FIELDS, id=parent_id)
        if not parent or parent['discussion_id'] != discussion_id:
            raise ApiProblem(400, 'parent_id must refer to a post in this discussion.')
    post = _insert(
        client,
        'posts',
        {
            'discussion_id': discussion_id,
            'user_id': profile['id'],
            'body': payload['body'].strip(),
            'parent_id': parent_id,
        },
        POST_FIELDS,
    )
    return JsonResponse({'post': post}, status=201)


@api_errors
@api_methods('PATCH', 'DELETE')
def post_detail(request: HttpRequest, post_id: str):
    post_id = _uuid(post_id, 'post_id')
    client, profile = _authenticated_user(request)
    post = _get_one(client, 'posts', POST_FIELDS, id=post_id)
    if not post:
        raise ApiProblem(404, 'Post not found.')
    discussion = _get_one(client, 'discussions', DISCUSSION_FIELDS, id=post['discussion_id'])
    forum = _get_one(client, 'forums', 'id,course_id', id=discussion['forum_id']) if discussion else None
    if not forum:
        raise ApiProblem(404, 'Discussion forum not found.')
    role = str(profile.get('role', '')).strip().lower()
    is_staff = role == 'admin'
    if role == 'admin':
        _require_course_staff(client, profile, forum['course_id'])
    elif role == 'tutor':
        course = _require_course_participant(client, profile, forum['course_id'])
        is_staff = course.get('instructor_id') == profile['id']
    if not is_staff and post['user_id'] != profile['id']:
        raise ApiProblem(403, 'Only the post author or course staff may change it.')
    if request.method == 'DELETE':
        _delete(client, 'posts', post_id)
        return JsonResponse({'deleted': True})
    payload = _allowed(_json_body(request), {'body'}, 'post')
    _text(payload, 'body', required=True)
    payload['body'] = payload['body'].strip()
    return JsonResponse({'post': _update(client, 'posts', post_id, payload, POST_FIELDS)})


@api_errors
@api_methods('GET', 'POST')
def lesson_comments(request: HttpRequest, lesson_id: str):
    lesson_id = _uuid(lesson_id, 'lesson_id')
    client = _client(request)
    lesson = _get_one(
        client,
        'lesson',
        'id,module_id,comments_enabled',
        id=lesson_id,
    )
    if not lesson:
        raise ApiProblem(404, 'Lesson not found.')
    course_id = _course_for_module(client, lesson['module_id'])
    if request.method == 'GET':
        _authorize_course_read(client, request, course_id)
        if not lesson.get('comments_enabled'):
            return JsonResponse({'results': []})
        rows = _all_rows(
            client.table('comments')
            .select(COMMENT_FIELDS)
            .eq('lesson_id', lesson_id)
            .order('created_at')
            .limit(500)
        )
        return JsonResponse({'results': rows})
    client, profile = _authenticated_user(request)
    _require_course_learner(client, profile, course_id)
    if not lesson.get('comments_enabled'):
        raise ApiProblem(403, 'Comments are not enabled for this lesson.')
    payload = _allowed(_json_body(request), {'description', 'upload_url'}, 'comment')
    _text(payload, 'description', required=True)
    upload_url = payload.get('upload_url')
    if upload_url is not None and (
        not isinstance(upload_url, str) or not upload_url.strip() or len(upload_url) > 2048
    ):
        raise ApiProblem(400, 'upload_url must be a non-empty string of at most 2048 characters or null.')
    comment = _insert(
        client,
        'comments',
        {
            'description': payload['description'].strip(),
            'user_id': profile['id'],
            'lesson_id': lesson_id,
            'upload_url': upload_url,
        },
        COMMENT_FIELDS,
    )
    return JsonResponse({'comment': comment}, status=201)


@api_errors
@api_methods('PATCH', 'DELETE')
def comment_detail(request: HttpRequest, comment_id: str):
    comment_id = _uuid(comment_id, 'comment_id')
    client, profile = _authenticated_user(request)
    comment = _get_one(client, 'comments', COMMENT_FIELDS, id=comment_id)
    if not comment:
        raise ApiProblem(404, 'Comment not found.')
    course_id, _ = _course_for_lesson(client, comment['lesson_id'])
    role = str(profile.get('role', '')).strip().lower()
    is_staff = role in {'tutor', 'admin'}
    if is_staff:
        _require_course_staff(client, profile, course_id)
    elif comment['user_id'] != profile['id']:
        raise ApiProblem(403, 'Only the comment author or course staff may change it.')
    if request.method == 'DELETE':
        _delete(client, 'comments', comment_id)
        return JsonResponse({'deleted': True})
    payload = _allowed(_json_body(request), {'description', 'upload_url'}, 'comment')
    if not payload:
        raise ApiProblem(400, 'Provide description or upload_url to update.')
    _text(payload, 'description')
    if 'description' in payload:
        payload['description'] = payload['description'].strip()
    if payload.get('upload_url') is not None and (
        not isinstance(payload['upload_url'], str)
        or not payload['upload_url'].strip()
        or len(payload['upload_url']) > 2048
    ):
        raise ApiProblem(400, 'upload_url must be a non-empty string of at most 2048 characters or null.')
    return JsonResponse({
        'comment': _update(client, 'comments', comment_id, payload, COMMENT_FIELDS),
    })


@api_errors
@api_methods('GET', 'POST')
def certificates(request: HttpRequest):
    client, profile = _authenticated_user(request)
    role = str(profile.get('role', '')).strip().lower()
    if request.method == 'GET':
        raw_limit = request.GET.get('limit', '50')
        raw_offset = request.GET.get('offset', '0')
        if not raw_limit.isascii() or not raw_limit.isdigit() or not 1 <= int(raw_limit) <= 200:
            raise ApiProblem(400, 'limit must be an integer between 1 and 200.')
        if not raw_offset.isascii() or not raw_offset.isdigit() or int(raw_offset) > 100000:
            raise ApiProblem(400, 'offset must be an integer between 0 and 100000.')
        limit = int(raw_limit)
        offset = _admin_analytics_offset(request)
        if role == 'student':
            query = (
                client.table('certificate')
                .select('id,course_id,user_id,issued_at', count='exact')
                .eq('user_id', profile['id'])
            )
        elif role == 'tutor':
            owned_courses = (
                client.table('course')
                .select('id')
                .eq('instructor_id', profile['id'])
                .execute()
                .data
            )
            course_ids = [course['id'] for course in owned_courses]
            if not course_ids:
                return JsonResponse({
                    'total': 0,
                    'limit': limit,
                    'offset': offset,
                    'results': [],
                })
            query = (
                client.table('certificate')
                .select('id,course_id,user_id,issued_at', count='exact')
                .in_('course_id', course_ids)
            )
        elif role == 'admin':
            query = (
                client.table('certificate')
                .select('id,course_id,user_id,issued_at', count='exact')
            )
        else:
            raise ApiProblem(403, 'You do not have permission to perform this action.')
        response = (
            query.order('issued_at', desc=True)
            .range(offset, offset + limit - 1)
            .execute()
        )
        rows = response.data
        count = getattr(response, 'count', None)
        total = count if isinstance(count, int) else 0
        course_ids = list({row['course_id'] for row in rows})
        courses_by_id = {}
        if course_ids:
            courses = (
                client.table('course')
                .select('id,title,slug,price,certificate_price,certificate,certificate_template')
                .in_('id', course_ids)
                .limit(200)
                .execute()
                .data
            )
            courses_by_id = {course['id']: course for course in courses}
            paid_certificate_courses = [
                course_id
                for course_id, course in courses_by_id.items()
                if int(course.get('price') or 0) <= 0
                    and int(course.get('certificate_price') or 0) > 0
            ]
            paid_certificates = set()
            if role == 'student' and paid_certificate_courses:
                payments = _all_rows(
                    client.table('lms_course_payments')
                    .select('course_id')
                    .eq('user_id', profile['id'])
                    .eq('purpose', 'certificate')
                    .eq('status', 'completed')
                    .in_('course_id', paid_certificate_courses)
                    .limit(200)
                )
                paid_certificates = {payment['course_id'] for payment in payments}
            rows = [
                {
                    **row,
                    'course_title': courses_by_id.get(row['course_id'], {}).get('title'),
                    'course_slug': courses_by_id.get(row['course_id'], {}).get('slug'),
                    'certificate_price': courses_by_id.get(row['course_id'], {}).get('certificate_price', 0),
                    'course_price': courses_by_id.get(row['course_id'], {}).get('price', 0),
                    'certificate_template': courses_by_id.get(row['course_id'], {}).get('certificate_template'),
                    'certificate_paid': (
                        int(courses_by_id.get(row['course_id'], {}).get('price') or 0) > 0
                        or row['course_id'] in paid_certificates
                    ),
                }
                for row in rows
            ]
        return JsonResponse({
            'total': total,
            'limit': limit,
            'offset': offset,
            'results': rows,
        })

    _require_role(profile, 'tutor', 'admin')
    payload = _allowed(_json_body(request), {'course_id', 'user_id'}, 'certificate')
    course_id = _uuid(payload.get('course_id'), 'course_id')
    user_id = _uuid(payload.get('user_id'), 'user_id')
    _require_course_staff(client, profile, course_id)
    complete = client.rpc(
        'is_lms_course_complete',
        {
            'p_user_id': user_id,
            'p_course_id': course_id,
        },
        get=True,
    ).execute().data
    if not complete:
        raise ApiProblem(
            409,
            'A certificate requires all lessons to be complete and every quiz and required assignment to be passed.',
        )
    certificate_fields = 'id,course_id,user_id,issued_at'
    certificates = (
        client.table('certificate')
        .upsert(
            {'course_id': course_id, 'user_id': user_id},
            on_conflict='course_id,user_id',
            ignore_duplicates=True,
        )
        .select(certificate_fields)
        .execute()
        .data
    )
    certificate = certificates[0] if certificates else (
        client.table('certificate')
        .select(certificate_fields)
        .eq('course_id', course_id)
        .eq('user_id', user_id)
        .maybe_single()
        .execute()
        .data
    )
    if not certificate:
        raise ApiProblem(502, 'The database did not return the issued certificate.')
    return JsonResponse({'certificate': certificate}, status=200)


@api_errors
@api_methods('GET')
def certificate_download_access(request: HttpRequest, certificate_id: str):
    certificate_id = _uuid(certificate_id, 'certificate_id')
    client, profile = _authenticated_user(request)
    _require_role(profile, 'student')
    certificate = _get_one(
        client,
        'certificate',
        'id,course_id,user_id',
        id=certificate_id,
        user_id=profile['id'],
    )
    if not certificate:
        raise ApiProblem(404, 'Certificate not found.')
    course = _get_one(
        client,
        'course',
        'id,price,certificate_price,certificate',
        id=certificate['course_id'],
    )
    if not course or not course.get('certificate'):
        raise ApiProblem(404, 'Certificate is not available for this course.')
    if int(course.get('price') or 0) > 0:
        return JsonResponse({'allowed': True, 'included': True})
    if int(course.get('certificate_price') or 0) < 500:
        raise ApiProblem(409, 'The tutor has not set a certificate price for this free course.')
    payment = _get_one(
        client,
        'lms_course_payments',
        'reference',
        user_id=profile['id'],
        course_id=certificate['course_id'],
        purpose='certificate',
        status='completed',
    )
    if not payment:
        raise ApiProblem(402, 'Payment is required to download this certificate.')
    return JsonResponse({'allowed': True, 'included': False})


def _public_certificate_record(certificate_id: str) -> dict:
    client = get_supabase_client()
    rows = client.rpc(
        'get_public_certificate_verification',
        {'p_certificate_id': certificate_id},
        get=True,
    ).execute().data
    if not rows:
        raise ApiProblem(404, 'Certificate not found.')
    return rows[0]


@api_errors
@api_methods('GET')
def certificate_verification(request: HttpRequest, certificate_id: str):
    certificate_id = _uuid(certificate_id, 'certificate_id')
    certificate = _public_certificate_record(certificate_id)
    response = JsonResponse({
        'valid': True,
        'certificate': certificate,
    })
    response['Cache-Control'] = 'no-store'
    return response


@api_errors
@api_methods('GET')
def certificate_qr_code(request: HttpRequest, certificate_id: str):
    certificate_id = _uuid(certificate_id, 'certificate_id')
    _public_certificate_record(certificate_id)
    verification_url = request.build_absolute_uri(
        reverse('api-certificate-verification', args=[certificate_id]),
    )
    qr_code = qrcode.QRCode(
        error_correction=qrcode.constants.ERROR_CORRECT_M,
        box_size=8,
        border=4,
    )
    qr_code.add_data(verification_url)
    qr_code.make(fit=True)
    image = qr_code.make_image(image_factory=SvgPathImage)
    output = BytesIO()
    image.save(output)
    response = HttpResponse(output.getvalue(), content_type='image/svg+xml')
    response['Cache-Control'] = 'no-store'
    response['X-Content-Type-Options'] = 'nosniff'
    return response


@api_errors
@api_methods('GET')
def admin_certificates(request: HttpRequest):
    client, profile = _authenticated_user(request)
    _require_role(profile, 'admin')

    certificate_id = request.GET.get('certificate_id')
    if certificate_id:
        certificate_id = _uuid(certificate_id, 'certificate_id')

    limit = _admin_analytics_limit(request, default=50)
    offset = _admin_analytics_offset(request)
    query = (
        client.table('certificate')
        .select('id,course_id,user_id,issued_at', count='exact')
        .order('issued_at', desc=True)
    )
    if certificate_id:
        query = query.eq('id', certificate_id)
    response = query.range(offset, offset + limit - 1).execute()
    rows = response.data
    if certificate_id and not rows:
        raise ApiProblem(404, 'Certificate not found.')

    user_ids = list({row['user_id'] for row in rows})
    course_ids = list({row['course_id'] for row in rows})
    users = (
        client.table('users')
        .select('id,first_name,second_name,email')
        .in_('id', user_ids)
        .execute()
        .data
        if user_ids else []
    )
    courses = (
        client.table('course')
        .select('id,title')
        .in_('id', course_ids)
        .execute()
        .data
        if course_ids else []
    )
    users_by_id = {user['id']: user for user in users}
    courses_by_id = {course['id']: course for course in courses}
    results = []
    for row in rows:
        user = users_by_id.get(row['user_id'], {})
        course = courses_by_id.get(row['course_id'], {})
        user_name = ' '.join(
            part for part in (user.get('first_name'), user.get('second_name')) if part
        ).strip() or user.get('email') or 'Unknown learner'
        results.append({
            **row,
            'user_name': user_name,
            'user_email': user.get('email'),
            'course_title': course.get('title') or 'Unknown course',
        })

    return JsonResponse({
        'total': response.count or 0,
        'limit': limit,
        'offset': offset,
        'results': results,
    })


@api_errors
@api_methods('GET', 'PUT')
def certificate_branding(request: HttpRequest):
    if request.method == 'GET':
        client = _client(request)
        branding = _get_one(client, 'lms_certificate_branding', CERTIFICATE_BRANDING_FIELDS, id=1)
        if not branding:
            raise ApiProblem(503, 'Certificate branding settings are not initialized.')
        return JsonResponse({'branding': branding})

    client, profile = _authenticated_user(request)
    _require_role(profile, 'admin')
    payload = _certificate_branding_payload(_json_body(request))
    rows = (
        client.table('lms_certificate_branding')
        .update(payload)
        .eq('id', 1)
        .select(CERTIFICATE_BRANDING_FIELDS)
        .execute()
        .data
    )
    if not rows:
        raise ApiProblem(500, 'Certificate branding settings could not be saved.')
    return JsonResponse({'branding': rows[0]})


@api_errors
@api_methods('POST')
def certificate_branding_asset(request: HttpRequest):
    client, profile = _authenticated_user(request)
    _require_role(profile, 'admin')
    asset_type = request.POST.get('asset_type')
    asset_fields = {'logo': 'logo_url', 'signature': 'signature_url'}
    if asset_type not in asset_fields:
        raise ApiProblem(400, 'asset_type must be logo or signature.')

    allowed_types = (
        PROFILE_IMAGE_TYPES
        if asset_type == 'logo'
        else {'.png': 'image/png'}
    )
    uploaded_file, extension, content_type = _upload_details(
        request,
        allowed_types,
        PROFILE_IMAGE_MAX_BYTES,
        'Certificate branding image',
    )
    if asset_type == 'signature' and extension != '.png':
        raise ApiProblem(415, 'Certificate signatures must be PNG files.')
    if not _image_signature_matches(uploaded_file, content_type):
        raise ApiProblem(415, 'The uploaded image contents do not match its file type.')

    path = f'{asset_type}/{uuid4().hex}{extension}'
    bucket_name = (
        PROFILE_IMAGE_BUCKET
        if asset_type == 'logo'
        else CERTIFICATE_BRANDING_BUCKET
    )
    _upload_to_storage(
        client,
        bucket_name,
        path,
        uploaded_file,
        content_type,
    )
    image_url = client.storage.from_(bucket_name).get_public_url(path)
    try:
        rows = (
            client.table('lms_certificate_branding')
            .update({asset_fields[asset_type]: image_url})
            .eq('id', 1)
            .select(CERTIFICATE_BRANDING_FIELDS)
            .execute()
            .data
        )
    except APIError:
        _remove_storage_object(client, bucket_name, path)
        raise
    if not rows:
        _remove_storage_object(client, bucket_name, path)
        raise ApiProblem(500, 'Certificate branding image could not be saved.')
    return JsonResponse({'branding': rows[0]}, status=201)


@api_errors
@api_methods('POST')
def password_reset(request: HttpRequest):
    payload = _allowed(_json_body(request), {'email', 'redirect_to'}, 'password reset')
    email = _body_string(payload, 'email')
    redirect_to = _body_string(payload, 'redirect_to')
    if not re.match(r'^https?://', redirect_to, re.I):
        raise ApiProblem(400, 'redirect_to must be an HTTP(S) URL.')

    supabase_url = os.environ.get('SUPABASE_URL', '').strip().rstrip('/')
    anon_key = os.environ.get('SUPABASE_ANON_KEY', '').strip()
    if not supabase_url or not anon_key:
        raise ApiProblem(503, 'Password reset is temporarily unavailable.')

    headers = {
        'apikey': anon_key,
        'Authorization': f'Bearer {anon_key}',
        'Content-Type': 'application/json',
    }
    body = {'email': email, 'redirect_to': redirect_to}
    last_error = None
    with httpx.Client(timeout=PASSWORD_RESET_TIMEOUT_SECONDS) as client:
        for attempt in range(2):
            try:
                response = client.post(
                    f'{supabase_url}/auth/v1/recover',
                    headers=headers,
                    json=body,
                )
            except httpx.TransportError as error:
                last_error = error
                if attempt == 0:
                    continue
                raise ApiProblem(503, 'Password reset is temporarily unavailable. Please try again.') from error

            if response.status_code in PASSWORD_RESET_RETRY_STATUSES and attempt == 0:
                continue
            if response.status_code in {200, 201, 202, 204}:
                return JsonResponse({'sent': True})
            if response.status_code in PASSWORD_RESET_RETRY_STATUSES:
                raise ApiProblem(503, 'Password reset is temporarily unavailable. Please try again.')

            try:
                upstream = response.json()
            except ValueError:
                upstream = {}
            message = (
                upstream.get('msg')
                or upstream.get('error_description')
                or upstream.get('message')
                or upstream.get('error')
            )
            if isinstance(message, str) and message:
                raise ApiProblem(
                    400 if 400 <= response.status_code < 500 else 503,
                    message,
                )
            raise ApiProblem(
                400 if 400 <= response.status_code < 500 else 503,
                'Password reset could not be completed.',
            )

    raise ApiProblem(503, 'Password reset is temporarily unavailable. Please try again.') from last_error


@api_errors
@api_methods('GET')
def xp_events(request: HttpRequest):
    client = _authenticated_client(request)
    raw_limit = request.GET.get('limit', '1000')
    if (
        not raw_limit.isascii()
        or not raw_limit.isdigit()
        or len(raw_limit) > 4
        or not 1 <= int(raw_limit) <= 1000
    ):
        raise ApiProblem(400, 'limit must be an integer between 1 and 1000.')
    response = client.rpc(
        'get_lms_xp_summary',
        {
            'p_limit': int(raw_limit),
            'p_offset': _admin_analytics_offset(request),
        },
        get=True,
    ).execute()
    if response is None or not isinstance(response.data, dict):
        raise ApiProblem(502, 'XP history could not be loaded.')
    return JsonResponse(response.data)


@api_errors
@api_methods('GET', 'PUT')
def xp_settings(request: HttpRequest):
    client, profile = _authenticated_user(request)
    _require_role(profile, 'admin')
    if request.method == 'GET':
        response = client.rpc('get_admin_lms_xp_settings', get=True).execute()
    else:
        payload = _allowed(_json_body(request), {'settings'}, 'XP settings')
        settings = payload.get('settings')
        expected_actions = {
            'lesson_completion',
            'course_completion',
            'discussion_post',
            'lesson_comment',
            'assignment_review',
            'quiz_completion',
        }
        if not isinstance(settings, dict) or set(settings) != expected_actions:
            raise ApiProblem(
                400,
                'settings must include lesson_completion, course_completion, '
                'discussion_post, lesson_comment, assignment_review, and quiz_completion only.',
            )
        for action, points in settings.items():
            if (
                not isinstance(points, int)
                or isinstance(points, bool)
                or not 0 <= points <= 10000
            ):
                raise ApiProblem(400, f'{action} must be an integer between 0 and 10000.')
        response = client.rpc(
            'update_admin_lms_xp_settings',
            {'p_settings': settings},
        ).execute()
    if response is None or not isinstance(response.data, dict):
        raise ApiProblem(502, 'XP settings could not be loaded.')
    return JsonResponse(response.data)


@api_errors
@api_methods('GET')
def student_analytics(request: HttpRequest):
    client = _authenticated_client(request)
    response = client.rpc('get_student_lms_analytics', get=True).execute()
    if response is None or not isinstance(response.data, dict):
        raise ApiProblem(502, 'Student analytics could not be loaded.')
    return JsonResponse({
        'analytics': response.data,
    })


@api_errors
@api_methods('GET')
def student_classmates(request: HttpRequest):
    client = _authenticated_client(request)
    response = client.rpc('get_student_classmates', get=True).execute()
    result = response.data
    if not isinstance(result, dict) or not isinstance(result.get('courses'), list):
        raise ApiProblem(502, 'Classmate information could not be loaded.')
    return JsonResponse({'courses': result['courses']})


@api_errors
@api_methods('GET')
def tutor_analytics(request: HttpRequest):
    client = _authenticated_client(request)
    response = client.rpc('get_tutor_lms_analytics', get=True).execute()
    if response is None or not isinstance(response.data, dict):
        raise ApiProblem(502, 'Tutor analytics could not be loaded.')
    return JsonResponse({'analytics': response.data})


@api_errors
@api_methods('GET')
def admin_analytics(request: HttpRequest):
    client = _authenticated_client(request)
    response = client.rpc('get_admin_lms_analytics', get=True).execute()
    if response is None or not isinstance(response.data, dict):
        raise ApiProblem(502, 'Admin analytics could not be loaded.')
    return JsonResponse(response.data)


def _admin_analytics_limit(request: HttpRequest, default: int = 100) -> int:
    raw_value = request.GET.get('limit')
    if raw_value is None:
        return default
    if not raw_value.isascii() or not raw_value.isdigit() or len(raw_value) > 3:
        raise ApiProblem(400, 'limit must be an integer between 1 and 500.')
    value = int(raw_value)
    if not 1 <= value <= 500:
        raise ApiProblem(400, 'limit must be an integer between 1 and 500.')
    return value


def _admin_analytics_offset(request: HttpRequest) -> int:
    raw_value = request.GET.get('offset', '0')
    if not raw_value.isascii() or not raw_value.isdigit() or len(raw_value) > 6:
        raise ApiProblem(400, 'offset must be an integer between 0 and 100000.')
    value = int(raw_value)
    if value > 100000:
        raise ApiProblem(400, 'offset must be an integer between 0 and 100000.')
    return value


@api_errors
@api_methods('GET')
def admin_at_risk_learners(request: HttpRequest):
    client = _authenticated_client(request)
    limit = _admin_analytics_limit(request)
    inactive_days_value = request.GET.get('inactive_days', '14')
    if not inactive_days_value.isascii() or not inactive_days_value.isdigit():
        raise ApiProblem(400, 'inactive_days must be an integer between 1 and 90.')
    inactive_days = int(inactive_days_value)
    if not 1 <= inactive_days <= 90:
        raise ApiProblem(400, 'inactive_days must be an integer between 1 and 90.')
    response = client.rpc(
        'get_admin_lms_at_risk_learners',
        {
            'p_limit': limit,
            'p_offset': _admin_analytics_offset(request),
            'p_inactive_days': inactive_days,
        },
        get=True,
    ).execute()
    if response is None or not isinstance(response.data, dict):
        raise ApiProblem(502, 'At-risk learner analytics could not be loaded.')
    return JsonResponse(response.data)


@api_errors
@api_methods('GET')
def admin_course_health(request: HttpRequest):
    client = _authenticated_client(request)
    response = client.rpc(
        'get_admin_lms_course_health',
        {
            'p_limit': _admin_analytics_limit(request),
            'p_offset': _admin_analytics_offset(request),
        },
        get=True,
    ).execute()
    if response is None or not isinstance(response.data, dict):
        raise ApiProblem(502, 'Course health analytics could not be loaded.')
    return JsonResponse(response.data)


@api_errors
@api_methods('GET')
def admin_pending_work(request: HttpRequest):
    client = _authenticated_client(request)
    response = client.rpc(
        'get_admin_lms_pending_work',
        {
            'p_limit': _admin_analytics_limit(request),
            'p_offset': _admin_analytics_offset(request),
        },
        get=True,
    ).execute()
    if response is None or not isinstance(response.data, dict):
        raise ApiProblem(502, 'Pending work analytics could not be loaded.')
    return JsonResponse(response.data)


@api_errors
@api_methods('GET')
def tutor_students(request: HttpRequest):
    client, profile = _authenticated_user(request)
    _require_role(profile, 'tutor', 'admin')
    rows = _all_rows(client.rpc('get_tutor_student_enrollments', get=True))
    return JsonResponse({'results': rows})


@api_errors
@api_methods('GET')
def admin_audit_logs(request: HttpRequest):
    client = _authenticated_client(request)

    action = request.GET.get('action')
    if action is not None and (
        len(action) > 100 or not re.fullmatch(r'[a-z_.]+', action)
    ):
        raise ApiProblem(400, 'action may contain lowercase letters, underscores, and periods only.')

    entity_type = request.GET.get('entity_type')
    allowed_entity_types = {
        'users',
        'course',
        'categories',
        'module',
        'lesson',
        'quizzes',
        'question',
        'answer_options',
        'assignment',
        'assignment_upload',
        'enrollment',
        'forums',
        'discussions',
        'posts',
        'comments',
        'certificate',
        'client_error_reports',
        'lms_xp_settings',
        'lms_payment_settings',
    }
    if entity_type is not None and entity_type not in allowed_entity_types:
        raise ApiProblem(400, 'entity_type is not supported.')

    response = client.rpc(
        'get_admin_audit_logs',
        {
            'p_limit': _admin_analytics_limit(request, default=50),
            'p_offset': _admin_analytics_offset(request),
            'p_action': action or None,
            'p_entity_type': entity_type or None,
        },
        get=True,
    ).execute()
    if response is None or not isinstance(response.data, dict):
        raise ApiProblem(502, 'Audit logs could not be loaded.')
    return JsonResponse(response.data)


def _admin_user_report(request: HttpRequest, procedure: str, error_message: str):
    client = _authenticated_client(request)
    response = client.rpc(
        procedure,
        {
            'p_limit': _admin_analytics_limit(request),
            'p_offset': _admin_analytics_offset(request),
        },
        get=True,
    ).execute()
    if response is None or not isinstance(response.data, dict):
        raise ApiProblem(502, error_message)
    return JsonResponse(response.data)


@api_errors
@api_methods('GET')
def admin_tutor_report(request: HttpRequest):
    return _admin_user_report(
        request,
        'get_admin_lms_tutor_report',
        'Tutor report could not be loaded.',
    )


@api_errors
@api_methods('GET')
def admin_student_report(request: HttpRequest):
    return _admin_user_report(
        request,
        'get_admin_lms_student_report',
        'Student report could not be loaded.',
    )
