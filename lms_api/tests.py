from datetime import timedelta
from types import SimpleNamespace
from unittest.mock import ANY, MagicMock, call, patch
from uuid import uuid4

from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import Client as DjangoClient, TestCase, override_settings
from django.utils import timezone
from httpx import RemoteProtocolError
from postgrest.exceptions import APIError

from . import supabase_client
from .supabase_client import SupabaseConfigurationError, get_supabase_client
from .views import (
    ApiProblem,
    TUTOR_COURSE_FIELDS,
    _course_submission_storage_paths,
    _course_rating_summaries,
    _completion_timing,
    _validate_certificate_pricing,
    _attach_public_course_instructors,
    _is_course_rating_eligible,
    _public_course_rating_notes,
    _validate_course_fields,
    _validate_tutor_profile_fields,
    _validate_course_rating,
    _validate_course_rating_note,
    _validate_weekly_plan_curriculum_references,
    _sanitize_weekly_plan_references,
)
from .workflow_views import (
    _certificate_branding_payload,
    _image_signature_matches,
    _require_course_learner,
    _validate_category_parent,
)


class FakePostgrestQuery:
    def __init__(self, rows):
        self.rows = rows
        self.filters = {}
        self.members = {}
        self.start = 0
        self.end = None
        self.max_rows = None

    def select(self, fields, count=None):
        self.selected_fields = fields
        return self

    def eq(self, field, value):
        self.filters[field] = value
        return self

    def in_(self, field, values):
        self.members[field] = set(values)
        return self

    def order(self, field, desc=False):
        self.ordering = (field, desc)
        return self

    def limit(self, count):
        self.max_rows = count
        return self

    def range(self, start, end):
        self.start = start
        self.end = end
        return self

    def execute(self):
        rows = [
            row for row in self.rows
            if all(row.get(field) == value for field, value in self.filters.items())
            and all(row.get(field) in values for field, values in self.members.items())
        ]
        if self.end is not None:
            rows = rows[self.start:self.end + 1]
        elif self.max_rows is not None:
            rows = rows[:self.max_rows]
        return SimpleNamespace(data=rows)


class LmsApiTests(TestCase):
    @patch('lms_api.workflow_views._get_one')
    def test_category_parent_must_be_a_top_level_category(self, get_one):
        client = MagicMock()
        parent_id = str(uuid4())
        get_one.return_value = {'id': parent_id, 'parent_id': None}

        self.assertEqual(_validate_category_parent(client, parent_id), parent_id)
        with self.assertRaisesMessage(ApiProblem, 'A category cannot be its own parent.'):
            _validate_category_parent(client, parent_id, parent_id)

        get_one.return_value = {'id': parent_id, 'parent_id': str(uuid4())}
        with self.assertRaisesMessage(
            ApiProblem, 'parent_id must reference a top-level category.'
        ):
            _validate_category_parent(client, parent_id)

    @patch('lms_api.workflow_views._client')
    def test_category_list_includes_parent_ids_without_a_100_row_cap(self, get_client):
        rows = [
            {'id': str(uuid4()), 'name': f'Category {index}', 'parent_id': None}
            for index in range(101)
        ]
        client = MagicMock()
        query = MagicMock()
        client.table.return_value.select.return_value.order.return_value = query
        query.range.return_value.execute.return_value.data = rows
        get_client.return_value = client

        response = self.client.get('/api/categories/')

        self.assertEqual(response.status_code, 200)
        self.assertEqual(len(response.json()['results']), 101)
        self.assertIsNone(response.json()['results'][0]['parent_id'])
        client.table.return_value.select.assert_called_once_with(
            'id,name,slug,description,parent_id,created_at,updated_at'
        )
        query.range.assert_called_once_with(0, 999)

    @patch('lms_api.workflow_views._authenticated_client')
    def test_student_classmates_returns_course_members(self, authenticated_client):
        client = MagicMock()
        courses = [{
            'course_id': str(uuid4()),
            'course_title': 'Python Basics',
            'members': [{
                'user_id': str(uuid4()),
                'full_name': 'Alex Student',
                'avatar': None,
                'xp_total': 25,
                'rank': 1,
                'is_me': True,
            }],
        }]
        client.rpc.return_value.execute.return_value.data = {'courses': courses}
        authenticated_client.return_value = client

        response = self.client.get(
            '/api/analytics/student/classmates/',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json(), {'courses': courses})
        client.rpc.assert_called_once_with('get_student_classmates', get=True)

    @patch('lms_api.workflow_views._authenticated_client')
    def test_student_classmates_rejects_non_students(self, authenticated_client):
        client = MagicMock()
        client.rpc.return_value.execute.side_effect = APIError({
            'code': '42501',
            'message': 'Student role required',
        })
        authenticated_client.return_value = client

        response = self.client.get(
            '/api/analytics/student/classmates/',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 403)
        client.rpc.assert_called_once_with('get_student_classmates', get=True)

    @patch('lms_api.workflow_views._authenticated_client')
    def test_student_classmates_reports_invalid_database_response(self, authenticated_client):
        client = MagicMock()
        client.rpc.return_value.execute.return_value.data = []
        authenticated_client.return_value = client

        response = self.client.get(
            '/api/analytics/student/classmates/',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 502)
        self.assertEqual(
            response.json(),
            {'error': 'Classmate information could not be loaded.'},
        )

    @patch('lms_api.workflow_views._authenticated_user')
    def test_lesson_progress_can_be_scoped_to_one_course(self, authenticated_user):
        user_id, course_id = str(uuid4()), str(uuid4())
        module_id, course_lesson_id, other_lesson_id = (
            str(uuid4()), str(uuid4()), str(uuid4()),
        )
        tables = {
            'module': [{'id': module_id, 'course_id': course_id}],
            'lesson': [
                {'id': course_lesson_id, 'module_id': module_id},
                {'id': other_lesson_id, 'module_id': str(uuid4())},
            ],
            'lesson_progress': [
                {
                    'id': str(uuid4()),
                    'user_id': user_id,
                    'lesson_id': course_lesson_id,
                    'completed_at': '2026-12-01T10:00:00+00:00',
                },
                {
                    'id': str(uuid4()),
                    'user_id': user_id,
                    'lesson_id': other_lesson_id,
                    'completed_at': '2026-12-01T11:00:00+00:00',
                },
            ],
        }
        client = SimpleNamespace(table=lambda name: FakePostgrestQuery(tables[name]))
        authenticated_user.return_value = (client, {'id': user_id, 'role': 'Tutor'})

        response = self.client.get(
            f'/api/lesson-progress/?course_id={course_id}',
        )

        self.assertEqual(response.status_code, 200)
        self.assertEqual(
            [row['lesson_id'] for row in response.json()['results']],
            [course_lesson_id],
        )

    def test_general_course_level_is_accepted(self):
        self.assertEqual(
            _validate_course_fields({'level': 'General'}, {'level'}),
            {'level': 'General'},
        )

        with self.assertRaises(ApiProblem) as error:
            _validate_course_fields({'level': 'Expert'}, {'level'})

        self.assertEqual(error.exception.status, 400)

    def test_course_rating_accepts_only_integer_stars_from_one_to_five(self):
        for rating in (1, 5):
            with self.subTest(rating=rating):
                self.assertEqual(_validate_course_rating(rating), rating)

        for rating in (0, 6, 2.5, True, '5'):
            with self.subTest(rating=rating):
                with self.assertRaises(ApiProblem) as error:
                    _validate_course_rating(rating)

                self.assertEqual(error.exception.status, 400)

    def test_rating_eligibility_allows_active_or_completed_enrollments(self):
        now = timezone.now()
        self.assertTrue(_is_course_rating_eligible([{
            'expires_at': (now + timedelta(days=1)).isoformat(),
            'completed_at': None,
        }]))
        self.assertTrue(_is_course_rating_eligible([{
            'expires_at': (now - timedelta(days=1)).isoformat(),
            'completed_at': now.isoformat(),
        }]))
        self.assertFalse(_is_course_rating_eligible([{
            'expires_at': (now - timedelta(days=1)).isoformat(),
            'completed_at': None,
        }]))
        self.assertFalse(_is_course_rating_eligible([]))

    def test_optional_rating_note_is_trimmed_and_bounded(self):
        self.assertIsNone(_validate_course_rating_note(None))
        self.assertIsNone(_validate_course_rating_note('   '))
        self.assertEqual(_validate_course_rating_note('  Helpful course.  '), 'Helpful course.')
        self.assertEqual(_validate_course_rating_note('x' * 1000), 'x' * 1000)

        for value in (42, 'x' * 1001):
            with self.subTest(value_length=len(str(value))):
                with self.assertRaises(ApiProblem) as error:
                    _validate_course_rating_note(value)

                self.assertEqual(error.exception.status, 400)

    def test_course_outcomes_and_requirements_must_be_text_lists(self):
        payload = {
            'outcomes': ['Build an application', 'Write tests'],
            'requirements': ['Basic computer skills'],
        }

        self.assertEqual(
            _validate_course_fields(payload, {'outcomes', 'requirements'}),
            payload,
        )
        for field, value in (
            ('outcomes', 'Build an application'),
            ('requirements', ['Basic computer skills', 42]),
        ):
            with self.subTest(field=field, value=value):
                with self.assertRaises(ApiProblem) as error:
                    _validate_course_fields(
                        {field: value},
                        {'outcomes', 'requirements'},
                    )

                self.assertEqual(error.exception.status, 400)
                self.assertEqual(
                    error.exception.message,
                    f'{field} must be a list of strings.',
                )

    def test_course_language_is_required_when_provided_and_trimmed(self):
        self.assertEqual(
            _validate_course_fields({'language': '  french  '}, {'language'}),
            {'language': 'French'},
        )
        for value in ('', '  ', 'Kinyarwanda', 'x' * 101, 42):
            with self.subTest(value=value):
                with self.assertRaises(ApiProblem):
                    _validate_course_fields({'language': value}, {'language'})

    def test_tutor_profile_fields_validate_public_credentials_and_cv_links(self):
        self.assertEqual(_validate_tutor_profile_fields({'cv_url': '  '}), {'cv_url': ''})
        self.assertEqual(
            _validate_tutor_profile_fields({
                'area_of_expertise': '  Data science  ',
                'academic_credentials': 'MSc, Example University',
                'cv_url': 'https://example.test/tutor-cv.pdf',
            }),
            {
                'area_of_expertise': 'Data science',
                'academic_credentials': 'MSc, Example University',
                'cv_url': 'https://example.test/tutor-cv.pdf',
            },
        )
        for value in (
            'http://example.test/cv.pdf',
            'javascript:alert(1)',
            'not a URL',
            'https://[invalid',
        ):
            with self.subTest(value=value):
                with self.assertRaises(ApiProblem) as error:
                    _validate_tutor_profile_fields({'cv_url': value})
                self.assertEqual(error.exception.status, 400)

    def test_course_thumbnail_url_is_nullable_and_limited(self):
        self.assertEqual(
            _validate_course_fields(
                {'thumbnail_url': None},
                {'thumbnail_url'},
            ),
            {'thumbnail_url': None},
        )
        self.assertEqual(
            _validate_course_fields(
                {'thumbnail_url': 'https://example.test/course.png'},
                {'thumbnail_url'},
            ),
            {'thumbnail_url': 'https://example.test/course.png'},
        )
        for value in ('', 'x' * 2049):
            with self.subTest(value_length=len(value)):
                with self.assertRaises(ApiProblem) as error:
                    _validate_course_fields(
                        {'thumbnail_url': value},
                        {'thumbnail_url'},
                    )
                self.assertEqual(error.exception.status, 400)

    def test_course_certificate_flag_requires_boolean(self):
        self.assertEqual(
            _validate_course_fields(
                {'certificate': True},
                {'certificate'},
            ),
            {'certificate': True},
        )
        self.assertEqual(
            _validate_course_fields(
                {'certificate': False},
                {'certificate'},
            ),
            {'certificate': False},
        )
        with self.assertRaises(ApiProblem) as error:
            _validate_course_fields(
                {'certificate': 'true'},
                {'certificate'},
            )
        self.assertEqual(error.exception.status, 400)
        self.assertEqual(error.exception.message, 'certificate must be a boolean.')

    def test_course_certificate_template_accepts_only_supported_designs(self):
        supported_templates = {'techbridge-achievement'}
        for template in supported_templates:
            with self.subTest(template=template):
                self.assertEqual(
                    _validate_course_fields(
                        {'certificate_template': template},
                        TUTOR_COURSE_FIELDS,
                    ),
                    {'certificate_template': template},
                )

        for template in (None, '', 'classic-completion', 'unknown-design', True, [], {}):
            with self.subTest(template=template):
                with self.assertRaises(ApiProblem) as error:
                    _validate_course_fields(
                        {'certificate_template': template},
                        TUTOR_COURSE_FIELDS,
                    )
                self.assertEqual(error.exception.status, 400)

    def test_certificate_branding_fields_are_bounded_and_trimmed(self):
        self.assertEqual(
            _certificate_branding_payload({
                'company_slogan': '  Learn with purpose  ',
                'signatory_name': '  A. Person ',
            }),
            {'company_slogan': 'Learn with purpose', 'signatory_name': 'A. Person'},
        )
        with self.assertRaisesMessage(ApiProblem, 'At least one certificate branding field'):
            _certificate_branding_payload({})
        with self.assertRaisesMessage(ApiProblem, 'company_slogan must not exceed 120 characters.'):
            _certificate_branding_payload({'company_slogan': 'x' * 121})
        with self.assertRaisesMessage(ApiProblem, 'Unsupported certificate branding fields'):
            _certificate_branding_payload({'logo_url': 'https://example.com/logo.png'})

    def test_certificate_branding_upload_checks_image_file_signature(self):
        valid_png = SimpleUploadedFile('logo.png', b'\x89PNG\r\n\x1a\nbody')
        invalid_png = SimpleUploadedFile('logo.png', b'not a png file')
        self.assertTrue(_image_signature_matches(valid_png, 'image/png'))
        self.assertFalse(_image_signature_matches(invalid_png, 'image/png'))

    def test_course_timeframe_must_be_a_bounded_integer(self):
        self.assertEqual(
            _validate_course_fields(
                {'timeframe_days': 90},
                {'timeframe_days'},
            ),
            {'timeframe_days': 90},
        )
        for value in (0, 3651, 1.5, True, '30'):
            with self.subTest(value=value):
                with self.assertRaises(ApiProblem) as error:
                    _validate_course_fields(
                        {'timeframe_days': value},
                        {'timeframe_days'},
                    )
                self.assertEqual(error.exception.status, 400)

    def test_completion_timing_compares_completion_with_course_deadline(self):
        started = timezone.now()
        deadline = started + timedelta(days=30)
        self.assertEqual(_completion_timing(started, None, 30), (None, None))
        self.assertEqual(_completion_timing(started, deadline, None), (None, None))
        self.assertEqual(
            _completion_timing(started, started + timedelta(days=2), 30),
            ('on_time', 2.0),
        )
        self.assertEqual(
            _completion_timing(started, deadline - timedelta(microseconds=1), 30),
            ('on_time', 30.0),
        )
        self.assertEqual(_completion_timing(started, deadline, 30), ('on_time', 30.0))
        self.assertEqual(
            _completion_timing(started, deadline + timedelta(hours=12), 30),
            ('late', 30.5),
        )

    def test_certificate_price_is_zero_or_supported_by_payment_provider(self):
        for value in (0, 500, 10000000):
            with self.subTest(value=value):
                self.assertEqual(
                    _validate_course_fields(
                        {'certificate_price': value},
                        TUTOR_COURSE_FIELDS,
                    ),
                    {'certificate_price': value},
                )
        for value in (-1, 1, 499, 10000001, True, 500.0, '500'):
            with self.subTest(value=value):
                with self.assertRaises(ApiProblem):
                    _validate_course_fields(
                        {'certificate_price': value},
                        TUTOR_COURSE_FIELDS,
                    )

    def test_free_certificate_courses_must_set_a_tutor_fee(self):
        _validate_certificate_pricing({'certificate': True, 'price': 10000})
        _validate_certificate_pricing(
            {'certificate': True},
            {'certificate': True, 'price': 10000},
        )
        _validate_certificate_pricing(
            {'certificate_price': 500},
            {'certificate': True, 'price': 0},
        )
        with self.assertRaisesMessage(
            ApiProblem,
            'Free courses offering certificates must set a certificate_price',
        ):
            _validate_certificate_pricing({'certificate': True, 'price': 0})

    def test_weekly_plan_requires_sequential_weeks_and_unique_task_ids(self):
        first_task, second_task = str(uuid4()), str(uuid4())
        plan = [{
            'week_number': 1,
            'title': 'Foundations',
            'focus': 'Set up the environment',
            'tasks': [{'id': first_task, 'title': 'Install tools'}],
        }, {
            'week_number': 2,
            'title': 'Practice',
            'focus': 'Build a small project',
            'tasks': [{'id': second_task, 'title': 'Write a program'}],
        }]
        self.assertEqual(
            _validate_course_fields({'weekly_plan': plan}, {'weekly_plan'}),
            {'weekly_plan': plan},
        )

        invalid_plan = [
            [{**plan[0], 'week_number': 2}],
            [plan[0], {**plan[1], 'tasks': [{'id': first_task, 'title': 'Duplicate'}]}],
        ]
        for value in invalid_plan:
            with self.subTest(value=value):
                with self.assertRaises(ApiProblem) as error:
                    _validate_course_fields({'weekly_plan': value}, {'weekly_plan'})
                self.assertEqual(error.exception.status, 400)

    def test_weekly_plan_curriculum_references_must_belong_to_course_and_module(self):
        course_id, other_course_id = str(uuid4()), str(uuid4())
        module_id, other_module_id, lesson_id = (
            str(uuid4()), str(uuid4()), str(uuid4())
        )
        plan = [{
            'week_number': 1,
            'title': 'Foundations',
            'focus': 'Start here',
            'tasks': [{
                'id': str(uuid4()),
                'title': 'Complete the first lesson',
                'module_id': module_id,
                'lesson_id': lesson_id,
            }],
        }]

        valid_client = MagicMock()
        valid_client.table.side_effect = lambda table: FakePostgrestQuery({
            'module': [{'id': module_id, 'course_id': course_id}],
            'lesson': [{'id': lesson_id, 'module_id': module_id}],
        }[table])
        _validate_weekly_plan_curriculum_references(valid_client, course_id, plan)

        invalid_references = (
            (
                {'module': [{'id': module_id, 'course_id': other_course_id}],
                 'lesson': [{'id': lesson_id, 'module_id': module_id}]},
                'module',
            ),
            (
                {'module': [{'id': module_id, 'course_id': course_id}],
                 'lesson': [{'id': lesson_id, 'module_id': other_module_id}]},
                'lesson',
            ),
        )
        for rows, invalid_reference in invalid_references:
            with self.subTest(invalid_reference=invalid_reference):
                client = MagicMock()
                client.table.side_effect = lambda table, rows=rows: FakePostgrestQuery(
                    rows[table]
                )
                with self.assertRaises(ApiProblem) as error:
                    _validate_weekly_plan_curriculum_references(client, course_id, plan)
                self.assertEqual(error.exception.status, 400)

    def test_weekly_plan_accepts_optional_module_and_lesson_references(self):
        module_id, lesson_id = str(uuid4()), str(uuid4())
        plan = [{
            'week_number': 1,
            'title': 'Foundations',
            'focus': 'Start here',
            'tasks': [
                {'id': str(uuid4()), 'title': 'Study the module', 'module_id': module_id},
                {
                    'id': str(uuid4()),
                    'title': 'Complete the first lesson',
                    'module_id': module_id,
                    'lesson_id': lesson_id,
                },
            ],
        }]

        validated = _validate_course_fields({'weekly_plan': plan}, {'weekly_plan'})
        self.assertEqual(validated['weekly_plan'][0]['tasks'][0]['module_id'], module_id)
        self.assertEqual(validated['weekly_plan'][0]['tasks'][1]['lesson_id'], lesson_id)

    def test_weekly_plan_lesson_reference_requires_module_and_valid_uuid(self):
        task = {
            'id': str(uuid4()),
            'title': 'Complete the lesson',
            'lesson_id': str(uuid4()),
        }
        plan = [{
            'week_number': 1,
            'title': 'Foundations',
            'focus': 'Start here',
            'tasks': [task],
        }]

        with self.assertRaises(ApiProblem) as error:
            _validate_course_fields({'weekly_plan': plan}, {'weekly_plan'})
        self.assertIn('requires module_id', error.exception.message)

        task['module_id'] = 'not-a-uuid'
        with self.assertRaises(ApiProblem) as error:
            _validate_course_fields({'weekly_plan': plan}, {'weekly_plan'})
        self.assertEqual(error.exception.status, 400)

    def test_root_lists_api_and_documentation(self):
        response = self.client.get('/')

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json()['documentation'], 'http://testserver/api/docs/')
        self.assertIn(
            {'method': 'GET, POST', 'path': '/api/courses/'},
            response.json()['endpoints'],
        )
        self.assertIn(
            {'method': 'GET', 'path': '/api/features/learning-paths/'},
            response.json()['endpoints'],
        )
        self.assertIn(
            {'method': 'GET', 'path': '/api/features/learning-paths/{slug}/'},
            response.json()['endpoints'],
        )
        self.assertIn(
            {'method': 'GET', 'path': '/api/analytics/student/'},
            response.json()['endpoints'],
        )
        self.assertIn(
            {'method': 'GET', 'path': '/api/analytics/admin/'},
            response.json()['endpoints'],
        )
        self.assertIn(
            {'method': 'GET', 'path': '/api/analytics/admin/at-risk-learners/'},
            response.json()['endpoints'],
        )
        self.assertIn(
            {'method': 'GET', 'path': '/api/analytics/admin/courses/'},
            response.json()['endpoints'],
        )
        self.assertIn(
            {'method': 'GET', 'path': '/api/analytics/admin/pending-work/'},
            response.json()['endpoints'],
        )
        self.assertIn(
            {'method': 'GET', 'path': '/api/admin/users/'},
            response.json()['endpoints'],
        )
        self.assertIn(
            {'method': 'POST', 'path': '/api/errors/'},
            response.json()['endpoints'],
        )
        self.assertIn(
            {'method': 'GET', 'path': '/api/admin/error-reports/'},
            response.json()['endpoints'],
        )
        self.assertIn(
            {'method': 'PATCH', 'path': '/api/admin/error-reports/{report_id}/'},
            response.json()['endpoints'],
        )
        self.assertIn(
            {'method': 'GET', 'path': '/api/admin/signup-requests/'},
            response.json()['endpoints'],
        )
        self.assertIn(
            {'method': 'POST', 'path': '/api/admin/signup-requests/{user_id}/approve/'},
            response.json()['endpoints'],
        )
        self.assertIn(
            {'method': 'GET', 'path': '/api/admin/certificates/'},
            response.json()['endpoints'],
        )
        self.assertIn(
            {'method': 'GET, PUT', 'path': '/api/xp/settings/'},
            response.json()['endpoints'],
        )
        self.assertIn(
            {'method': 'POST', 'path': '/api/uploads/profile-image/'},
            response.json()['endpoints'],
        )
        self.assertIn(
            {'method': 'PATCH', 'path': '/api/me/tutor-profile/'},
            response.json()['endpoints'],
        )
        self.assertIn(
            {'method': 'POST', 'path': '/api/courses/{course_id}/thumbnail/'},
            response.json()['endpoints'],
        )
        self.assertIn(
            {'method': 'GET, PATCH, DELETE', 'path': '/api/courses/{course_id}/'},
            response.json()['endpoints'],
        )
        self.assertIn(
            {'method': 'GET', 'path': '/api/courses/{course_id}/instructor/'},
            response.json()['endpoints'],
        )
        self.assertIn(
            {'method': 'GET', 'path': '/api/tutor/students/'},
            response.json()['endpoints'],
        )

    @patch('lms_api.views._authenticated_user')
    def test_client_error_report_requires_explicit_valid_payload(self, authenticated_user):
        user_id = str(uuid4())
        client = MagicMock()
        client.table.return_value.insert.return_value.execute.return_value.data = [{
            'id': str(uuid4()),
            'application': 'student',
        }]
        authenticated_user.return_value = (client, {'id': user_id, 'role': 'Student'})

        response = self.client.post(
            '/api/errors/',
            data={
                'application': 'student',
                'message': 'Request failed: Bearer eyJabcdefghijk.abcdefghijk.abcdefghijk',
                'stack': 'at load (app.js:1:2)',
                'pathname': '/student/dashboard',
            },
            content_type='application/json',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 201)
        client.table.assert_called_once_with('client_error_reports')
        client.table.return_value.insert.assert_called_once_with({
            'user_id': user_id,
            'application': 'student',
            'message': 'Request failed: Bearer [redacted]',
            'stack': 'at load (app.js:1:2)',
            'pathname': '/student/dashboard',
        })

        invalid = self.client.post(
            '/api/errors/',
            data={
                'application': 'student',
                'message': 'Failure',
                'pathname': '/student/dashboard?token=secret',
            },
            content_type='application/json',
            HTTP_AUTHORIZATION='Bearer test-token',
        )
        self.assertEqual(invalid.status_code, 400)

    @patch('lms_api.views._authenticated_user')
    def test_admin_error_reports_are_admin_only(self, authenticated_user):
        client = MagicMock()
        authenticated_user.return_value = (client, {'id': str(uuid4()), 'role': 'Tutor'})

        forbidden = self.client.get(
            '/api/admin/error-reports/',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(forbidden.status_code, 403)
        client.table.assert_not_called()

        authenticated_user.return_value = (client, {'id': str(uuid4()), 'role': 'Admin'})
        client.table.return_value.select.return_value.order.return_value.limit.return_value.execute.return_value.data = []
        allowed = self.client.get(
            '/api/admin/error-reports/',
            HTTP_AUTHORIZATION='Bearer test-token',
        )
        self.assertEqual(allowed.status_code, 200)
        self.assertEqual(allowed.json(), {'results': []})

    @patch('lms_api.views._authenticated_user')
    def test_admin_can_update_error_report_status(self, authenticated_user):
        report_id = str(uuid4())
        report = {
            'id': report_id,
            'status': 'resolved',
            'application': 'student',
        }
        client = MagicMock()
        client.rpc.return_value.execute.return_value.data = {'report': report}
        authenticated_user.return_value = (
            client,
            {'id': str(uuid4()), 'role': 'Admin'},
        )

        response = self.client.patch(
            f'/api/admin/error-reports/{report_id}/',
            data={'status': 'resolved'},
            content_type='application/json',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json(), {'report': report})
        client.rpc.assert_called_once_with(
            'update_admin_client_error_report_status',
            {'p_report_id': report_id, 'p_status': 'resolved'},
        )

    @patch('lms_api.views._authenticated_user')
    def test_admin_error_report_status_rejects_invalid_values(self, authenticated_user):
        client = MagicMock()
        authenticated_user.return_value = (
            client,
            {'id': str(uuid4()), 'role': 'Admin'},
        )

        response = self.client.patch(
            f'/api/admin/error-reports/{uuid4()}/',
            data={'status': 'ignored'},
            content_type='application/json',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 400)
        client.rpc.assert_not_called()

    @patch('lms_api.views._public_course_rating_notes', return_value=[])
    @patch('lms_api.views._attach_course_rating_summaries')
    @patch('lms_api.views.get_supabase_client')
    def test_public_course_detail_accepts_a_course_slug(
        self,
        get_client,
        attach_ratings,
        get_rating_notes,
    ):
        course_id = str(uuid4())
        slug = 'certificate-in-microsoft-word-applications'
        course = {'id': course_id, 'slug': slug, 'status': 'Published'}
        client = MagicMock()
        query = client.table.return_value.select.return_value
        query.eq.return_value = query
        query.maybe_single.return_value.execute.return_value.data = course
        get_client.return_value = client
        attach_ratings.side_effect = lambda _client, rows: rows

        response = self.client.get(f'/api/courses/{slug}/')

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json(), {'course': {**course, 'rating_notes': []}})
        self.assertEqual(
            [call.args for call in query.eq.call_args_list],
            [('slug', slug), ('status', 'Published')],
        )
        get_rating_notes.assert_called_once_with(client, course_id)

    @patch('lms_api.workflow_views._client')
    def test_learning_paths_list_includes_published_courses_only(self, get_client):
        path_id, course_id, draft_course_id = str(uuid4()), str(uuid4()), str(uuid4())
        client = MagicMock()
        client.table.side_effect = lambda name: FakePostgrestQuery({
            'learning_paths': [{
                'id': path_id,
                'slug': 'cloud-foundations',
                'title': 'Cloud Foundations',
                'description': 'A guided cloud track.',
                'summary': 'Build cloud skills.',
                'category': 'Cloud',
                'duration': '8 weeks',
                'level': 'Beginner',
                'featured': True,
                'skills': ['Cloud architecture'],
                'position': 1,
                'is_published': True,
            }],
            'learning_path_courses': [
                {
                    'learning_path_id': path_id,
                    'course_id': course_id,
                    'position': 1,
                },
                {
                    'learning_path_id': path_id,
                    'course_id': draft_course_id,
                    'position': 2,
                },
            ],
            'course': [
                {
                    'id': course_id,
                    'title': 'Cloud Essentials',
                    'slug': 'cloud-essentials',
                    'summary': 'Cloud basics.',
                    'level': 'Fundamental',
                    'status': 'Published',
                },
                {
                    'id': draft_course_id,
                    'title': 'Unpublished Course',
                    'slug': 'unpublished-course',
                    'summary': 'Draft course.',
                    'level': 'Fundamental',
                    'status': 'Draft',
                },
            ],
        }[name])
        get_client.return_value = client

        response = self.client.get('/api/features/learning-paths/')

        self.assertEqual(response.status_code, 200)
        path = response.json()['results'][0]
        self.assertEqual(path['id'], path_id)
        self.assertEqual(path['course_count'], 1)
        self.assertEqual(path['courses'][0]['id'], course_id)

    @patch('lms_api.workflow_views._client')
    def test_learning_path_detail_returns_404_for_unpublished_or_unknown_path(self, get_client):
        client = MagicMock()
        client.table.return_value = FakePostgrestQuery([])
        get_client.return_value = client

        response = self.client.get('/api/features/learning-paths/missing-path/')

        self.assertEqual(response.status_code, 404)

    @patch('lms_api.views._authenticated_user')
    def test_admin_user_directory_filters_and_bounds_results(self, authenticated_user):
        user = {
            'id': str(uuid4()),
            'first_name': 'Amina',
            'second_name': 'Khan',
            'email': 'amina@example.test',
            'role': 'Tutor',
            'created_at': '2026-12-01T10:00:00+00:00',
        }
        query = MagicMock()
        query.select.return_value = query
        query.eq.return_value = query
        query.or_.return_value = query
        query.order.return_value = query
        query.range.return_value = query
        query.execute.return_value = SimpleNamespace(data=[user], count=17)
        client = MagicMock()
        client.table.return_value = query
        authenticated_user.return_value = (client, {'id': str(uuid4()), 'role': 'Admin'})

        response = self.client.get(
            '/api/admin/users/?role=instructor&search=Amina&limit=10&offset=20',
        )

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json(), {
            'total': 17,
            'limit': 10,
            'offset': 20,
            'results': [user],
        })
        query.select.assert_called_once_with(
            'id,first_name,second_name,email,role,avatar,bio,created_at',
            count='exact',
        )
        query.eq.assert_called_once_with('role', 'Tutor')
        query.or_.assert_called_once_with(
            'first_name.ilike.*Amina*,second_name.ilike.*Amina*,email.ilike.*Amina*',
        )
        query.range.assert_called_once_with(20, 29)

    @patch('lms_api.views._authenticated_user')
    def test_admin_user_directory_rejects_non_admins_and_invalid_queries(
        self,
        authenticated_user,
    ):
        client = MagicMock()
        authenticated_user.return_value = (client, {'id': str(uuid4()), 'role': 'Tutor'})

        response = self.client.get('/api/admin/users/')
        self.assertEqual(response.status_code, 403)
        client.table.assert_not_called()

        authenticated_user.return_value = (client, {'id': str(uuid4()), 'role': 'Admin'})
        response = self.client.get('/api/admin/users/?limit=101')
        self.assertEqual(response.status_code, 400)
        client.table.assert_not_called()

        response = self.client.get('/api/admin/users/?search=Amina%2Crole.eq.Admin')
        self.assertEqual(response.status_code, 400)
        client.table.assert_not_called()

    @patch('lms_api.views._authenticated_user')
    def test_admin_can_change_another_users_role(self, authenticated_user):
        user_id = str(uuid4())
        user = {
            'id': user_id,
            'first_name': 'Amina',
            'second_name': 'Khan',
            'email': 'amina@example.test',
            'role': 'Tutor',
        }
        client = MagicMock()
        client.rpc.return_value.execute.return_value.data = {'user': user}
        authenticated_user.return_value = (client, {'id': str(uuid4()), 'role': 'Admin'})

        response = self.client.patch(
            f'/api/admin/users/{user_id}/role/',
            data={'role': 'tutor'},
            content_type='application/json',
        )

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json(), {'user': user})
        client.rpc.assert_called_once_with(
            'update_admin_user_role',
            {'p_user_id': user_id, 'p_role': 'Tutor'},
        )

    @patch('lms_api.views._authenticated_user')
    def test_role_changes_reject_non_admins_and_invalid_roles(
        self,
        authenticated_user,
    ):
        client = MagicMock()
        authenticated_user.return_value = (client, {'id': str(uuid4()), 'role': 'Student'})

        response = self.client.patch(
            f'/api/admin/users/{uuid4()}/role/',
            data={'role': 'Admin'},
            content_type='application/json',
        )
        self.assertEqual(response.status_code, 403)
        client.rpc.assert_not_called()

        authenticated_user.return_value = (client, {'id': str(uuid4()), 'role': 'Admin'})
        response = self.client.patch(
            f'/api/admin/users/{uuid4()}/role/',
            data={'role': 'Owner'},
            content_type='application/json',
        )
        self.assertEqual(response.status_code, 400)
        client.rpc.assert_not_called()

    @patch('lms_api.views._authenticated_user')
    def test_admin_signup_requests_are_paginated_and_admin_only(self, authenticated_user):
        applicant = {
            'id': str(uuid4()),
            'first_name': 'Alex',
            'second_name': 'Example',
            'email': 'alex@example.test',
            'created_at': '2026-12-25T10:00:00+00:00',
        }
        client = MagicMock()
        query = client.table.return_value.select.return_value
        query.eq.return_value.order.return_value.range.return_value.execute.return_value = (
            SimpleNamespace(count=1, data=[applicant])
        )
        authenticated_user.return_value = (client, {'id': str(uuid4()), 'role': 'Admin'})

        response = self.client.get('/api/admin/signup-requests/?limit=10&offset=20')

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json(), {
            'total': 1,
            'limit': 10,
            'offset': 20,
            'results': [applicant],
        })
        client.table.assert_called_once_with('users')
        client.table.return_value.select.assert_called_once_with(
            'id,first_name,second_name,email,created_at',
            count='exact',
        )
        query.eq.assert_called_once_with('admin_signup_status', 'pending')
        query.eq.return_value.order.assert_called_once_with('created_at', desc=True)
        query.eq.return_value.order.return_value.range.assert_called_once_with(20, 29)

        authenticated_user.return_value = (client, {'id': str(uuid4()), 'role': 'Student'})
        response = self.client.get('/api/admin/signup-requests/')
        self.assertEqual(response.status_code, 403)

    @patch('lms_api.views._authenticated_user')
    def test_admin_can_approve_pending_signup_request(self, authenticated_user):
        user_id = str(uuid4())
        approved_user = {
            'id': user_id,
            'first_name': 'Alex',
            'second_name': 'Example',
            'email': 'alex@example.test',
            'role': 'Admin',
            'admin_signup_status': 'approved',
        }
        client = MagicMock()
        client.rpc.return_value.execute.return_value.data = {'user': approved_user}
        authenticated_user.return_value = (client, {'id': str(uuid4()), 'role': 'Admin'})

        response = self.client.post(f'/api/admin/signup-requests/{user_id}/approve/')

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json(), {'user': approved_user})
        client.rpc.assert_called_once_with(
            'approve_admin_signup_request',
            {'p_user_id': user_id},
        )

        response = self.client.post('/api/admin/signup-requests/not-a-uuid/approve/')
        self.assertEqual(response.status_code, 400)
        client.rpc.assert_called_once()

        authenticated_user.return_value = (client, {'id': str(uuid4()), 'role': 'Tutor'})
        response = self.client.post(f'/api/admin/signup-requests/{user_id}/approve/')
        self.assertEqual(response.status_code, 403)
        client.rpc.assert_called_once()

    @patch('lms_api.workflow_views._authenticated_user')
    def test_admin_certificate_list_is_paginated_and_enriched(self, authenticated_user):
        user_id, course_id = str(uuid4()), str(uuid4())
        certificate = {
            'id': str(uuid4()),
            'user_id': user_id,
            'course_id': course_id,
            'issued_at': '2026-12-01T10:00:00+00:00',
        }
        certificate_query = MagicMock()
        certificate_query.select.return_value = certificate_query
        certificate_query.order.return_value = certificate_query
        certificate_query.range.return_value = certificate_query
        certificate_query.execute.return_value = SimpleNamespace(
            data=[certificate],
            count=12,
        )
        users_query = MagicMock()
        users_query.select.return_value = users_query
        users_query.in_.return_value = users_query
        users_query.execute.return_value = SimpleNamespace(data=[{
            'id': user_id,
            'first_name': 'Amina',
            'second_name': 'Khan',
            'email': 'amina@example.test',
        }])
        courses_query = MagicMock()
        courses_query.select.return_value = courses_query
        courses_query.in_.return_value = courses_query
        courses_query.execute.return_value = SimpleNamespace(data=[{
            'id': course_id,
            'title': 'Networking Basics',
        }])
        client = MagicMock()
        client.table.side_effect = [certificate_query, users_query, courses_query]
        authenticated_user.return_value = (client, {'id': str(uuid4()), 'role': 'Admin'})

        response = self.client.get('/api/admin/certificates/?limit=10&offset=20')

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json(), {
            'total': 12,
            'limit': 10,
            'offset': 20,
            'results': [{
                **certificate,
                'user_name': 'Amina Khan',
                'user_email': 'amina@example.test',
                'course_title': 'Networking Basics',
            }],
        })
        certificate_query.range.assert_called_once_with(20, 29)

    @patch('lms_api.workflow_views._require_course_staff')
    @patch('lms_api.workflow_views._authenticated_user')
    def test_staff_certificate_issue_returns_existing_auto_issued_certificate(
        self,
        authenticated_user,
        require_course_staff,
    ):
        user_id, course_id = str(uuid4()), str(uuid4())
        certificate = {
            'id': str(uuid4()),
            'user_id': user_id,
            'course_id': course_id,
            'issued_at': '2026-12-01T10:00:00+00:00',
        }
        client = MagicMock()
        client.rpc.return_value.execute.return_value.data = True
        upsert_query = MagicMock()
        upsert_query.upsert.return_value = upsert_query
        upsert_query.select.return_value = upsert_query
        upsert_query.execute.return_value = SimpleNamespace(data=[])
        existing_query = MagicMock()
        existing_query.select.return_value = existing_query
        existing_query.eq.return_value = existing_query
        existing_query.maybe_single.return_value = existing_query
        existing_query.execute.return_value = SimpleNamespace(data=certificate)
        client.table.side_effect = [upsert_query, existing_query]
        profile = {'id': str(uuid4()), 'role': 'Tutor'}
        authenticated_user.return_value = (client, profile)

        response = self.client.post(
            '/api/certificates/',
            data={'course_id': course_id, 'user_id': user_id},
            content_type='application/json',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json(), {'certificate': certificate})
        require_course_staff.assert_called_once_with(client, profile, course_id)
        upsert_query.upsert.assert_called_once_with(
            {'course_id': course_id, 'user_id': user_id},
            on_conflict='course_id,user_id',
            ignore_duplicates=True,
        )

    @patch('lms_api.workflow_views._require_course_staff')
    @patch('lms_api.workflow_views._authenticated_user')
    def test_staff_cannot_issue_certificate_before_assessments_are_passed(
        self,
        authenticated_user,
        require_course_staff,
    ):
        user_id, course_id = str(uuid4()), str(uuid4())
        client = MagicMock()
        client.rpc.return_value.execute.return_value.data = False
        authenticated_user.return_value = (
            client,
            {'id': str(uuid4()), 'role': 'Admin'},
        )

        response = self.client.post(
            '/api/certificates/',
            data={'course_id': course_id, 'user_id': user_id},
            content_type='application/json',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 409)
        self.assertIn('required assignment to be passed', response.json()['error'])
        client.table.assert_not_called()
        client.rpc.assert_called_once_with(
            'is_lms_course_complete',
            {'p_user_id': user_id, 'p_course_id': course_id},
            get=True,
        )
        require_course_staff.assert_called_once_with(
            client,
            {'id': ANY, 'role': 'Admin'},
            course_id,
        )

    @patch('lms_api.workflow_views._authenticated_user')
    def test_tutor_certificate_list_is_scoped_to_owned_courses(self, authenticated_user):
        tutor_id, owned_course_id = str(uuid4()), str(uuid4())
        certificate = {
            'id': str(uuid4()),
            'user_id': str(uuid4()),
            'course_id': owned_course_id,
            'issued_at': '2026-12-01T10:00:00+00:00',
        }
        owned_query = MagicMock()
        owned_query.select.return_value = owned_query
        owned_query.eq.return_value = owned_query
        owned_query.execute.return_value = SimpleNamespace(data=[{'id': owned_course_id}])
        certificate_query = MagicMock()
        certificate_query.select.return_value = certificate_query
        certificate_query.in_.return_value = certificate_query
        certificate_query.order.return_value = certificate_query
        certificate_query.range.return_value = certificate_query
        certificate_query.execute.return_value = SimpleNamespace(
            data=[certificate],
            count=1,
        )
        course_query = MagicMock()
        course_query.select.return_value = course_query
        course_query.in_.return_value = course_query
        course_query.limit.return_value = course_query
        course_query.execute.return_value = SimpleNamespace(data=[{
            'id': owned_course_id,
            'title': 'Owned course',
            'slug': 'owned-course',
        }])
        client = MagicMock()
        client.table.side_effect = [owned_query, certificate_query, course_query]
        authenticated_user.return_value = (client, {'id': tutor_id, 'role': 'Tutor'})

        response = self.client.get('/api/certificates/?limit=25&offset=10')

        self.assertEqual(response.status_code, 200)
        owned_query.eq.assert_called_once_with('instructor_id', tutor_id)
        certificate_query.in_.assert_called_once_with('course_id', [owned_course_id])
        certificate_query.range.assert_called_once_with(10, 34)

    @patch('lms_api.workflow_views._authenticated_user')
    def test_student_can_retrieve_certificate_without_current_enrollment(self, authenticated_user):
        user_id, course_id = str(uuid4()), str(uuid4())
        certificate = {
            'id': str(uuid4()),
            'user_id': user_id,
            'course_id': course_id,
            'issued_at': '2026-12-01T10:00:00+00:00',
        }
        certificate_query = MagicMock()
        certificate_query.select.return_value = certificate_query
        certificate_query.eq.return_value = certificate_query
        certificate_query.order.return_value = certificate_query
        certificate_query.limit.return_value = certificate_query
        certificate_query.range.return_value = certificate_query
        certificate_query.execute.return_value = SimpleNamespace(data=[certificate])
        course_query = MagicMock()
        course_query.select.return_value = course_query
        course_query.in_.return_value = course_query
        course_query.limit.return_value = course_query
        course_query.execute.return_value = SimpleNamespace(data=[{
            'id': course_id,
            'title': 'Networking Basics',
            'slug': 'networking-basics',
        }])
        client = MagicMock()
        client.table.side_effect = [certificate_query, course_query]
        authenticated_user.return_value = (client, {'id': user_id, 'role': 'Student'})

        response = self.client.get('/api/certificates/')

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json(), {
            'total': 0,
            'limit': 50,
            'offset': 0,
            'results': [{
                **certificate,
                'course_title': 'Networking Basics',
                'course_slug': 'networking-basics',
                'certificate_price': 0,
                'course_price': 0,
                'certificate_template': None,
                'certificate_paid': False,
            }],
        })
        client.table.assert_any_call('certificate')
        client.table.assert_any_call('course')

    @patch('lms_api.workflow_views.get_supabase_client')
    def test_public_certificate_verification_returns_identity_and_validity(self, get_client):
        certificate_id = str(uuid4())
        certificate = {
            'certificate_id': certificate_id,
            'recipient_name': 'Alex Student',
            'course_title': 'Networking Basics',
            'issued_at': '2026-12-01T10:00:00+00:00',
        }
        client = MagicMock()
        client.rpc.return_value.execute.return_value.data = [certificate]
        get_client.return_value = client

        response = self.client.get(
            f'/api/certificates/{certificate_id}/verify/',
        )

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json(), {'valid': True, 'certificate': certificate})
        self.assertEqual(response['Cache-Control'], 'no-store')
        client.rpc.assert_called_once_with(
            'get_public_certificate_verification',
            {'p_certificate_id': certificate_id},
            get=True,
        )

    @patch('lms_api.workflow_views.get_supabase_client')
    def test_public_certificate_verification_rejects_unknown_certificate(self, get_client):
        certificate_id = str(uuid4())
        client = MagicMock()
        client.rpc.return_value.execute.return_value.data = []
        get_client.return_value = client

        response = self.client.get(
            f'/api/certificates/{certificate_id}/verify/',
        )

        self.assertEqual(response.status_code, 404)
        self.assertEqual(response.json(), {'error': 'Certificate not found.'})

    @patch('lms_api.workflow_views.get_supabase_client')
    def test_public_certificate_qr_returns_svg_for_existing_certificate(self, get_client):
        certificate_id = str(uuid4())
        client = MagicMock()
        client.rpc.return_value.execute.return_value.data = [{
            'certificate_id': certificate_id,
            'recipient_name': 'Alex Student',
            'course_title': 'Networking Basics',
            'issued_at': '2026-12-01T10:00:00+00:00',
        }]
        get_client.return_value = client

        response = self.client.get(
            f'/api/certificates/{certificate_id}/qr/',
        )

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response['Content-Type'], 'image/svg+xml')
        self.assertEqual(response['Cache-Control'], 'no-store')
        self.assertIn(b'<svg', response.content)

    def test_api_docs_serves_styled_html(self):
        response = self.client.get('/api/docs/')

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response['Content-Type'], 'text/html; charset=utf-8')
        self.assertIn(b'Techbridge LMS API', response.content)
        self.assertIn(b'lms_api/api_docs.css', response.content)

    @override_settings(CORS_ALLOWED_ORIGINS=['https://student.example'])
    def test_api_allows_configured_cross_origin_preflight(self):
        response = self.client.options(
            '/api/health/',
            HTTP_ORIGIN='https://student.example',
            HTTP_ACCESS_CONTROL_REQUEST_METHOD='GET',
            HTTP_ACCESS_CONTROL_REQUEST_HEADERS='authorization,content-type',
        )

        self.assertEqual(response.status_code, 200)
        self.assertEqual(
            response['Access-Control-Allow-Origin'],
            'https://student.example',
        )
        self.assertIn('authorization', response['Access-Control-Allow-Headers'])

    def test_profile_requires_bearer_token(self):
        response = self.client.get('/api/me/')

        self.assertEqual(response.status_code, 401)
        self.assertEqual(response.json(), {'error': 'A Supabase access token is required.'})

    @patch('lms_api.views._authenticated_user')
    def test_profile_patch_updates_own_profile_through_rpc(self, authenticated_user):
        profile_id = str(uuid4())
        updated_profile = {
            'id': profile_id,
            'first_name': 'Ada',
            'second_name': 'Lovelace',
            'website': 'https://example.com',
        }
        client = MagicMock()
        client.rpc.return_value.execute.return_value.data = updated_profile
        authenticated_user.return_value = (client, {'id': profile_id, 'role': 'Admin'})

        response = self.client.patch(
            '/api/me/',
            data={
                'first_name': ' Ada ',
                'last_name': ' Lovelace ',
                'website': 'https://example.com',
            },
            content_type='application/json',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json(), {'profile': updated_profile})
        client.rpc.assert_called_once_with(
            'update_own_lms_profile',
            {
                'p_profile': {
                    'first_name': 'Ada',
                    'second_name': 'Lovelace',
                    'website': 'https://example.com',
                },
            },
        )

    @patch('lms_api.views._authenticated_user')
    def test_profile_patch_rejects_unsupported_fields(self, authenticated_user):
        client = MagicMock()
        authenticated_user.return_value = (
            client,
            {'id': str(uuid4()), 'role': 'Admin'},
        )

        response = self.client.patch(
            '/api/me/',
            data={'role': 'student'},
            content_type='application/json',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 400)
        self.assertIn('Unsupported profile fields', response.json()['error'])
        client.rpc.assert_not_called()

    @patch('lms_api.workflow_views._authenticated_client')
    def test_lesson_completion_uses_single_authorized_database_operation(
        self,
        authenticated_client,
    ):
        lesson_id = str(uuid4())
        progress = {'id': str(uuid4()), 'lesson_id': lesson_id}
        client = MagicMock()
        client.rpc.return_value.execute.return_value.data = progress
        authenticated_client.return_value = client

        response = self.client.post(
            f'/api/lessons/{lesson_id}/complete/',
            data={},
            content_type='application/json',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json(), {'progress': progress})
        client.rpc.assert_called_once_with(
            'complete_lms_lesson',
            {'p_lesson_id': lesson_id},
        )
        client.table.assert_not_called()

    @patch('lms_api.workflow_views._update')
    @patch('lms_api.workflow_views._require_course_staff')
    @patch('lms_api.workflow_views._authenticated_user')
    @patch('lms_api.workflow_views._course_for_lesson')
    @patch('lms_api.workflow_views._client')
    def test_course_staff_can_toggle_lesson_comments(
        self,
        get_client,
        course_for_lesson,
        authenticated_user,
        require_course_staff,
        update,
    ):
        lesson_id, course_id, module_id = str(uuid4()), str(uuid4()), str(uuid4())
        client = MagicMock()
        get_client.return_value = client
        course_for_lesson.return_value = (course_id, module_id)
        authenticated_user.return_value = (
            client,
            {'id': str(uuid4()), 'role': 'Tutor'},
        )
        update.return_value = {'id': lesson_id, 'comments_enabled': True}

        invalid_response = self.client.patch(
            f'/api/lessons/{lesson_id}/',
            data={'comments_enabled': 'true'},
            content_type='application/json',
            HTTP_AUTHORIZATION='Bearer test-token',
        )
        self.assertEqual(invalid_response.status_code, 400)
        self.assertEqual(
            invalid_response.json(),
            {'error': 'comments_enabled must be a boolean.'},
        )
        update.assert_not_called()

        response = self.client.patch(
            f'/api/lessons/{lesson_id}/',
            data={'comments_enabled': True},
            content_type='application/json',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json(), {'lesson': update.return_value})
        update.assert_called_once_with(
            client,
            'lesson',
            lesson_id,
            {'comments_enabled': True},
            'id,title,position,type,notes,module_id,content_url,xp_value,comments_enabled',
        )

    @patch('lms_api.workflow_views._all_rows')
    @patch('lms_api.workflow_views._authorize_course_read')
    @patch('lms_api.workflow_views._client')
    def test_course_modules_includes_lessons_in_one_batched_response(
        self,
        get_client,
        authorize_course_read,
        all_rows,
    ):
        course_id, first_module_id, second_module_id = (
            str(uuid4()),
            str(uuid4()),
            str(uuid4()),
        )
        modules = [
            {'id': first_module_id, 'title': 'First module', 'position': 1},
            {'id': second_module_id, 'title': 'Second module', 'position': 2},
        ]
        first_lesson = {
            'id': str(uuid4()),
            'module_id': first_module_id,
            'title': 'First lesson',
            'position': 1,
        }
        second_lesson = {
            'id': str(uuid4()),
            'module_id': second_module_id,
            'title': 'Second lesson',
            'position': 1,
        }
        client = MagicMock()
        get_client.return_value = client
        all_rows.side_effect = [modules, [first_lesson, second_lesson]]

        response = self.client.get(f'/api/courses/{course_id}/modules/')

        self.assertEqual(response.status_code, 200)
        results = response.json()['results']
        self.assertEqual(results[0]['lessons'], [first_lesson])
        self.assertEqual(results[1]['lessons'], [second_lesson])
        self.assertEqual(all_rows.call_count, 2)
        client.table.return_value.select.return_value.in_.assert_called_once_with(
            'module_id',
            [first_module_id, second_module_id],
        )

    @patch('lms_api.workflow_views._insert')
    @patch('lms_api.workflow_views._require_course_staff')
    @patch('lms_api.workflow_views._authenticated_user')
    @patch('lms_api.workflow_views._course_for_module')
    @patch('lms_api.workflow_views._client')
    def test_module_lesson_creation_reports_missing_comments_migration(
        self,
        get_client,
        course_for_module,
        authenticated_user,
        require_course_staff,
        insert,
    ):
        module_id, course_id = str(uuid4()), str(uuid4())
        client = MagicMock()
        get_client.return_value = client
        course_for_module.return_value = course_id
        authenticated_user.return_value = (
            client,
            {'id': str(uuid4()), 'role': 'Tutor'},
        )
        insert.side_effect = APIError({
            'code': 'PGRST204',
            'message': "Could not find the 'comments_enabled' column of 'lesson' in the schema cache",
        })

        response = self.client.post(
            f'/api/modules/{module_id}/lessons/',
            data={
                'title': 'Introduction',
                'position': 0,
                'type': 'Text',
                'comments_enabled': False,
            },
            content_type='application/json',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 503)
        self.assertIn(
            '20261230150000_lesson_comments_enabled.sql',
            response.json()['error'],
        )

    @patch('lms_api.workflow_views._insert')
    @patch('lms_api.workflow_views._require_course_learner')
    @patch('lms_api.workflow_views._authenticated_user')
    @patch('lms_api.workflow_views._course_for_module')
    @patch('lms_api.workflow_views._get_one')
    @patch('lms_api.workflow_views._client')
    def test_lesson_comments_cannot_be_posted_when_disabled(
        self,
        get_client,
        get_one,
        course_for_module,
        authenticated_user,
        require_course_learner,
        insert,
    ):
        lesson_id, course_id, module_id = str(uuid4()), str(uuid4()), str(uuid4())
        client = MagicMock()
        get_client.return_value = client
        get_one.return_value = {
            'id': lesson_id,
            'module_id': module_id,
            'comments_enabled': False,
        }
        course_for_module.return_value = course_id
        authenticated_user.return_value = (
            client,
            {'id': str(uuid4()), 'role': 'Student'},
        )

        response = self.client.post(
            f'/api/lessons/{lesson_id}/comments/',
            data={'description': 'A question about this lesson.'},
            content_type='application/json',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 403)
        self.assertEqual(
            response.json(),
            {'error': 'Comments are not enabled for this lesson.'},
        )
        require_course_learner.assert_called_once_with(
            client,
            authenticated_user.return_value[1],
            course_id,
        )
        insert.assert_not_called()

    @patch('lms_api.workflow_views._authorize_course_read')
    @patch('lms_api.workflow_views._course_for_module')
    @patch('lms_api.workflow_views._get_one')
    @patch('lms_api.workflow_views._client')
    def test_disabled_lesson_comments_are_not_returned(
        self,
        get_client,
        get_one,
        course_for_module,
        authorize_course_read,
    ):
        lesson_id, course_id, module_id = str(uuid4()), str(uuid4()), str(uuid4())
        client = MagicMock()
        get_client.return_value = client
        get_one.return_value = {
            'id': lesson_id,
            'module_id': module_id,
            'comments_enabled': False,
        }
        course_for_module.return_value = course_id

        response = self.client.get(
            f'/api/lessons/{lesson_id}/comments/',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json(), {'results': []})
        authorize_course_read.assert_called_once()
        client.table.assert_not_called()

    @patch('lms_api.workflow_views._authenticated_user')
    def test_assignment_grading_uses_single_authorized_database_operation(
        self,
        authenticated_user,
    ):
        submission_id = str(uuid4())
        submission = {'id': submission_id, 'score': 8, 'xp_value': 5}
        client = MagicMock()
        client.rpc.return_value.execute.return_value.data = submission
        authenticated_user.return_value = (
            client,
            {'id': str(uuid4()), 'role': 'Tutor'},
        )

        response = self.client.patch(
            f'/api/assignment-submissions/{submission_id}/',
            data={'score': 8},
            content_type='application/json',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json(), {'submission': submission})
        client.rpc.assert_called_once_with(
            'grade_lms_assignment_submission',
            {
                'p_submission_id': submission_id,
                'p_score': 8,
                'p_xp_value': None,
            },
        )
        client.table.assert_not_called()

    @patch('lms_api.workflow_views._all_rows')
    @patch('lms_api.workflow_views._authorize_course_read')
    @patch('lms_api.workflow_views._course_for_module')
    @patch('lms_api.workflow_views._client')
    def test_module_assignments_returns_assignment_rows(
        self,
        get_client,
        course_for_module,
        authorize_course_read,
        all_rows,
    ):
        module_id = str(uuid4())
        course_id = str(uuid4())
        assignments = [{
            'id': str(uuid4()),
            'title': 'Read-only assignment',
            'questions': 'Submit a response.',
            'module_id': module_id,
            'lesson_id': None,
            'total_score': 10,
            'pass_mark': 50,
        }]
        client = MagicMock()
        get_client.return_value = client
        course_for_module.return_value = course_id
        all_rows.return_value = assignments

        response = self.client.get(
            f'/api/modules/{module_id}/assignments/',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json(), {'results': assignments})
        client.table.assert_called_once_with('assignment')
        client.table.return_value.select.assert_called_once_with(
            'id,title,questions,module_id,lesson_id,total_score,pass_mark',
        )
        client.table.return_value.select.return_value.eq.assert_called_once_with(
            'module_id',
            module_id,
        )

    @patch('lms_api.workflow_views._insert')
    @patch('lms_api.workflow_views._require_course_staff')
    @patch('lms_api.workflow_views._authenticated_user')
    @patch('lms_api.workflow_views._course_for_module')
    @patch('lms_api.workflow_views._client')
    def test_module_assignment_defaults_pass_mark_to_fifty(
        self,
        get_client,
        course_for_module,
        authenticated_user,
        require_course_staff,
        insert,
    ):
        module_id, course_id = str(uuid4()), str(uuid4())
        client = MagicMock()
        get_client.return_value = client
        course_for_module.return_value = course_id
        authenticated_user.return_value = (
            client,
            {'id': str(uuid4()), 'role': 'Tutor'},
        )
        insert.return_value = {'id': str(uuid4()), 'pass_mark': 50}

        response = self.client.post(
            f'/api/modules/{module_id}/assignments/',
            data={'title': 'Assessment', 'questions': 'Complete this task.'},
            content_type='application/json',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 201)
        self.assertEqual(insert.call_args.args[2]['pass_mark'], 50)

    @patch('lms_api.workflow_views._insert')
    @patch('lms_api.workflow_views._get_one')
    @patch('lms_api.workflow_views._require_course_staff')
    @patch('lms_api.workflow_views._authenticated_user')
    @patch('lms_api.workflow_views._course_for_module')
    @patch('lms_api.workflow_views._client')
    def test_module_assignment_can_be_linked_to_a_lesson(
        self,
        get_client,
        course_for_module,
        authenticated_user,
        require_course_staff,
        get_one,
        insert,
    ):
        module_id, course_id, lesson_id = str(uuid4()), str(uuid4()), str(uuid4())
        client = MagicMock()
        get_client.return_value = client
        course_for_module.return_value = course_id
        authenticated_user.return_value = (
            client,
            {'id': str(uuid4()), 'role': 'Tutor'},
        )
        get_one.return_value = {'id': lesson_id, 'module_id': module_id}
        insert.return_value = {'id': str(uuid4()), 'lesson_id': lesson_id}

        response = self.client.post(
            f'/api/modules/{module_id}/assignments/',
            data={
                'title': 'Lesson assessment',
                'questions': 'Complete this task.',
                'lesson_id': lesson_id,
            },
            content_type='application/json',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 201)
        self.assertEqual(insert.call_args.args[2]['lesson_id'], lesson_id)

    @patch('lms_api.workflow_views._insert')
    @patch('lms_api.workflow_views._get_one')
    @patch('lms_api.workflow_views._require_course_staff')
    @patch('lms_api.workflow_views._authenticated_user')
    @patch('lms_api.workflow_views._course_for_module')
    @patch('lms_api.workflow_views._client')
    def test_module_assignment_rejects_lesson_from_another_module(
        self,
        get_client,
        course_for_module,
        authenticated_user,
        require_course_staff,
        get_one,
        insert,
    ):
        module_id, course_id, lesson_id = str(uuid4()), str(uuid4()), str(uuid4())
        client = MagicMock()
        get_client.return_value = client
        course_for_module.return_value = course_id
        authenticated_user.return_value = (
            client,
            {'id': str(uuid4()), 'role': 'Tutor'},
        )
        get_one.return_value = {'id': lesson_id, 'module_id': str(uuid4())}

        response = self.client.post(
            f'/api/modules/{module_id}/assignments/',
            data={
                'title': 'Lesson assessment',
                'questions': 'Complete this task.',
                'lesson_id': lesson_id,
            },
            content_type='application/json',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 400)
        self.assertIn('lesson_id must reference a lesson', response.json()['error'])
        insert.assert_not_called()

    @patch('lms_api.workflow_views._update')
    @patch('lms_api.workflow_views._require_course_staff')
    @patch('lms_api.workflow_views._authenticated_user')
    @patch('lms_api.workflow_views._course_for_assignment')
    @patch('lms_api.workflow_views._client')
    def test_assignment_pass_mark_can_be_updated(
        self,
        get_client,
        course_for_assignment,
        authenticated_user,
        require_course_staff,
        update,
    ):
        assignment_id, course_id = str(uuid4()), str(uuid4())
        client = MagicMock()
        get_client.return_value = client
        course_for_assignment.return_value = (course_id, str(uuid4()))
        authenticated_user.return_value = (
            client,
            {'id': str(uuid4()), 'role': 'Tutor'},
        )
        update.return_value = {'id': assignment_id, 'pass_mark': 75}

        response = self.client.patch(
            f'/api/assignments/{assignment_id}/',
            data={'pass_mark': 75},
            content_type='application/json',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 200)
        self.assertEqual(update.call_args.args[3], {'pass_mark': 75})

    @patch('lms_api.workflow_views._update')
    @patch('lms_api.workflow_views._get_one')
    @patch('lms_api.workflow_views._course_for_module')
    @patch('lms_api.workflow_views._require_course_staff')
    @patch('lms_api.workflow_views._authenticated_user')
    @patch('lms_api.workflow_views._course_for_assignment')
    @patch('lms_api.workflow_views._client')
    def test_assignment_module_and_lesson_can_be_updated(
        self,
        get_client,
        course_for_assignment,
        authenticated_user,
        require_course_staff,
        course_for_module,
        get_one,
        update,
    ):
        assignment_id, course_id = str(uuid4()), str(uuid4())
        module_id, lesson_id = str(uuid4()), str(uuid4())
        client = MagicMock()
        get_client.return_value = client
        course_for_assignment.return_value = (course_id, module_id)
        course_for_module.return_value = course_id
        authenticated_user.return_value = (
            client,
            {'id': str(uuid4()), 'role': 'Tutor'},
        )
        get_one.return_value = {'id': lesson_id, 'module_id': module_id}
        update.return_value = {'id': assignment_id, 'lesson_id': lesson_id}

        response = self.client.patch(
            f'/api/assignments/{assignment_id}/',
            data={'module_id': module_id, 'lesson_id': lesson_id},
            content_type='application/json',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 200)
        self.assertEqual(
            update.call_args.args[3],
            {'module_id': module_id, 'lesson_id': lesson_id},
        )

    @patch('lms_api.workflow_views._require_course_staff')
    @patch('lms_api.workflow_views._authenticated_user')
    @patch('lms_api.workflow_views._course_for_assignment')
    @patch('lms_api.workflow_views._client')
    def test_assignment_rejects_pass_mark_above_one_hundred(
        self,
        get_client,
        course_for_assignment,
        authenticated_user,
        require_course_staff,
    ):
        assignment_id, course_id = str(uuid4()), str(uuid4())
        client = MagicMock()
        get_client.return_value = client
        course_for_assignment.return_value = (course_id, str(uuid4()))
        authenticated_user.return_value = (
            client,
            {'id': str(uuid4()), 'role': 'Tutor'},
        )

        response = self.client.patch(
            f'/api/assignments/{assignment_id}/',
            data={'pass_mark': 101},
            content_type='application/json',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 400)
        client.table.assert_not_called()

    @patch('lms_api.workflow_views._authenticated_user')
    def test_assignment_grading_rejects_client_supplied_xp(
        self,
        authenticated_user,
    ):
        client = MagicMock()
        authenticated_user.return_value = (
            client,
            {'id': str(uuid4()), 'role': 'Tutor'},
        )

        response = self.client.patch(
            f'/api/assignment-submissions/{uuid4()}/',
            data={'score': 8, 'xp_value': 5000},
            content_type='application/json',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 400)
        client.rpc.assert_not_called()

    @patch('lms_api.views.get_supabase_client')
    def test_authenticated_profile_uses_one_postgrest_identity_call(self, get_client):
        profile = {'id': str(uuid4()), 'role': 'Student'}
        client = MagicMock()
        client.rpc.return_value.execute.return_value.data = profile
        get_client.return_value = client

        response = self.client.get(
            '/api/me/',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json(), {'profile': profile})
        get_client.assert_called_once_with('test-token')
        client.rpc.assert_called_once_with('get_current_lms_profile', get=True)
        client.auth.get_user.assert_not_called()
        client.table.assert_not_called()

    def test_read_only_course_rating_rpcs_use_get(self):
        course_id = str(uuid4())
        client = MagicMock()
        client.rpc.return_value.execute.return_value.data = [{
            'course_id': course_id,
            'avg_rating': 4.5,
            'total_reviews': 2,
        }]

        summary = _course_rating_summaries(client, [course_id])
        self.assertEqual(summary[course_id], {'avg_rating': 4.5, 'total_reviews': 2})
        client.rpc.assert_called_once_with(
            'get_course_rating_summaries',
            {'p_course_ids': [course_id]},
            get=True,
        )

        client.reset_mock()
        notes = [{'rating': 5, 'note': 'Helpful', 'created_at': '2026-12-01T10:00:00Z'}]
        client.rpc.return_value.execute.return_value.data = notes
        self.assertEqual(_public_course_rating_notes(client, course_id), notes)
        client.rpc.assert_called_once_with(
            'get_course_rating_notes',
            {'p_course_id': course_id},
            get=True,
        )

    @patch('lms_api.views.get_supabase_client')
    def test_transport_disconnect_returns_a_logged_bad_gateway(self, get_client):
        client = MagicMock()
        client.rpc.return_value.execute.side_effect = RemoteProtocolError(
            'Server disconnected',
        )
        get_client.return_value = client

        with self.assertLogs('lms_api.views', level='ERROR'):
            response = self.client.get(
                '/api/me/',
                HTTP_AUTHORIZATION='Bearer test-token',
            )

        self.assertEqual(response.status_code, 502)
        self.assertEqual(
            response.json(),
            {'error': 'The database connection could not be completed.'},
        )

    @patch('lms_api.workflow_views._authorize_course_read')
    @patch('lms_api.workflow_views._client')
    def test_course_forum_returns_null_when_no_forum_exists(self, get_client, authorize_course_read):
        course_id = str(uuid4())
        query = MagicMock()
        query.select.return_value = query
        query.eq.return_value = query
        query.maybe_single.return_value.execute.return_value = None
        client = MagicMock()
        client.table.return_value = query
        get_client.return_value = client

        response = self.client.get(f'/api/courses/{course_id}/forum/')

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json(), {'forum': None})
        authorize_course_read.assert_called_once()
        self.assertIs(authorize_course_read.call_args.args[0], client)
        self.assertEqual(authorize_course_read.call_args.args[2], course_id)

    @patch('lms_api.workflow_views._get_one')
    @patch('lms_api.workflow_views._authenticated_user')
    @patch('lms_api.workflow_views._client')
    def test_tutor_can_access_published_course_forum(
        self,
        get_client,
        authenticated_user,
        get_one,
    ):
        course_id, user_id, forum_id = str(uuid4()), str(uuid4()), str(uuid4())
        client = MagicMock()
        get_client.return_value = client
        authenticated_user.return_value = (client, {'id': user_id, 'role': 'Tutor'})
        get_one.side_effect = [
            {'id': course_id, 'instructor_id': str(uuid4()), 'status': 'Published'},
            {'id': forum_id, 'course_id': course_id},
        ]

        response = self.client.get(
            f'/api/courses/{course_id}/forum/',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json(), {'forum': {'id': forum_id, 'course_id': course_id}})

    @patch('lms_api.workflow_views._insert')
    @patch('lms_api.workflow_views._get_one')
    @patch('lms_api.workflow_views._authenticated_user')
    @patch('lms_api.workflow_views._client')
    def test_tutor_can_start_discussion_in_another_published_course(
        self,
        get_client,
        authenticated_user,
        get_one,
        insert,
    ):
        course_id, user_id, forum_id = str(uuid4()), str(uuid4()), str(uuid4())
        client = MagicMock()
        get_client.return_value = client
        authenticated_user.return_value = (
            client,
            {'id': user_id, 'role': 'Tutor', 'avatar': None},
        )
        get_one.side_effect = [
            {'id': forum_id, 'course_id': course_id},
            {'id': course_id, 'instructor_id': str(uuid4()), 'status': 'Published'},
        ]
        discussion = {
            'id': str(uuid4()),
            'title': 'A question',
            'forum_id': forum_id,
            'created_by': user_id,
        }
        insert.return_value = discussion

        response = self.client.post(
            f'/api/forums/{forum_id}/discussions/',
            data={'title': 'A question'},
            content_type='application/json',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 201)
        self.assertEqual(response.json(), {'discussion': discussion})
        self.assertEqual(insert.call_args.args[2]['created_by'], user_id)

    @patch('lms_api.workflow_views._get_one')
    @patch('lms_api.workflow_views._authenticated_user')
    @patch('lms_api.workflow_views._client')
    def test_tutor_cannot_learn_from_another_tutors_unpublished_course(
        self,
        get_client,
        authenticated_user,
        get_one,
    ):
        course_id, user_id = str(uuid4()), str(uuid4())
        client = MagicMock()
        get_client.return_value = client
        authenticated_user.return_value = (client, {'id': user_id, 'role': 'Tutor'})
        get_one.return_value = {
            'id': course_id,
            'instructor_id': str(uuid4()),
            'status': 'Draft',
        }

        response = self.client.get(
            f'/api/courses/{course_id}/forum/',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 403)

    @patch('lms_api.views.get_supabase_client')
    def test_public_course_instructor_returns_only_public_profile_fields(self, get_client):
        course_id = str(uuid4())
        instructor = {
            'id': str(uuid4()),
            'first_name': 'Amina',
            'second_name': 'Khan',
            'avatar': 'https://example.test/avatar.png',
            'country': 'Canada',
            'socials': {'website': 'https://example.test'},
            'bio': 'Experienced instructor focused on practical learning.',
        }
        client = MagicMock()
        client.rpc.return_value.execute.return_value.data = [instructor]
        get_client.return_value = client

        response = self.client.get(f'/api/courses/{course_id}/instructor/')

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json(), {'instructor': instructor})
        get_client.assert_called_once_with(None)
        client.rpc.assert_called_once_with(
            'get_public_course_instructor',
            {'p_course_id': course_id},
            get=True,
        )

    def test_course_list_attaches_public_instructor_names(self):
        course_id = str(uuid4())
        instructor_id = str(uuid4())
        client = MagicMock()
        client.rpc.return_value.execute.return_value.data = [{
            'course_id': course_id,
            'id': instructor_id,
            'first_name': 'Luutu',
            'second_name': 'Aaron',
            'full_name': 'Luutu Aaron',
        }]

        result = _attach_public_course_instructors(
            client,
            [{'id': course_id, 'status': 'Published'}],
        )

        self.assertEqual(result[0]['instructor_name'], 'Luutu Aaron')
        self.assertEqual(result[0]['instructor_first_name'], 'Luutu')
        client.rpc.assert_called_once_with(
            'get_public_course_instructor_profiles',
            {'p_course_ids': [course_id]},
            get=True,
        )

    @patch('lms_api.views._authenticated_user')
    def test_tutor_can_update_own_public_profile(self, authenticated_user):
        profile = {
            'id': str(uuid4()),
            'area_of_expertise': 'Data science',
        }
        client = MagicMock()
        client.rpc.return_value.execute.return_value = SimpleNamespace(data=profile)
        authenticated_user.return_value = (client, {'id': profile['id'], 'role': 'Tutor'})

        response = self.client.patch(
            '/api/me/tutor-profile/',
            data={'area_of_expertise': 'Data science'},
            content_type='application/json',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json(), {'profile': profile})
        client.rpc.assert_called_once_with(
            'update_own_tutor_profile',
            {'p_profile': {'area_of_expertise': 'Data science'}},
        )

    @patch('lms_api.views.get_supabase_client')
    def test_public_course_instructor_returns_404_when_missing(self, get_client):
        client = MagicMock()
        client.rpc.return_value.execute.return_value.data = []
        get_client.return_value = client

        response = self.client.get(f'/api/courses/{uuid4()}/instructor/')

        self.assertEqual(response.status_code, 404)
        self.assertEqual(response.json(), {'error': 'Course or instructor not found.'})

    @patch('lms_api.workflow_views._authenticated_user')
    def test_api_write_from_frontend_origin_is_not_blocked_by_csrf(self, authenticated_user):
        authenticated_user.return_value = (
            MagicMock(),
            {'id': str(uuid4()), 'role': 'Tutor'},
        )
        client = DjangoClient(enforce_csrf_checks=True)

        response = client.post(
            '/api/categories/',
            data={'name': 'Technology', 'slug': 'technology'},
            content_type='application/json',
            HTTP_AUTHORIZATION='Bearer test-token',
            HTTP_ORIGIN='http://localhost:3002',
        )

        self.assertEqual(response.status_code, 403)
        self.assertEqual(response.json(), {
            'error': 'You do not have permission to perform this action.',
        })

    def test_supabase_access_token_is_used_by_storage_client(self):
        supabase_client._client_cache.clear()
        with (
            patch.dict('os.environ', {
                'SUPABASE_URL': 'https://example.supabase.co',
                'SUPABASE_ANON_KEY': 'anon-key',
            }),
            patch('lms_api.supabase_client.create_client') as create_client,
        ):
            client = MagicMock()
            create_client.return_value = client

            get_supabase_client('user-access-token')

        options = create_client.call_args.kwargs['options']
        self.assertEqual(
            options.headers['Authorization'],
            'Bearer user-access-token',
        )
        client.postgrest.auth.assert_called_once_with('user-access-token')

    def test_supabase_client_is_reused_for_repeated_access_token(self):
        supabase_client._client_cache.clear()
        with (
            patch.dict('os.environ', {
                'SUPABASE_URL': 'https://example.supabase.co',
                'SUPABASE_ANON_KEY': 'anon-key',
            }),
            patch('lms_api.supabase_client.create_client') as create_client,
        ):
            client = MagicMock()
            create_client.return_value = client

            get_supabase_client('cached-access-token')
            get_supabase_client('cached-access-token')

        self.assertEqual(create_client.call_count, 1)
        client.postgrest.auth.assert_called_once_with('cached-access-token')

    @patch('lms_api.workflow_views._authenticated_user')
    def test_profile_image_upload_saves_public_avatar_url(self, authenticated_user):
        user_id = str(uuid4())
        client = MagicMock()
        bucket = client.storage.from_.return_value
        avatar_url = 'https://example.supabase.co/storage/v1/object/public/Profile_Images/avatar.png'
        bucket.get_public_url.return_value = avatar_url
        authenticated_user.return_value = (
            client,
            {'id': user_id, 'role': 'Student'},
        )

        response = self.client.post(
            '/api/uploads/profile-image/',
            {'file': SimpleUploadedFile('avatar.PNG', b'image-bytes')},
        )

        self.assertEqual(response.status_code, 201)
        self.assertEqual(response.json()['avatar'], avatar_url)
        path = response.json()['path']
        self.assertTrue(path.startswith(f'{user_id}/'))
        bucket.upload.assert_called_once()
        client.rpc.assert_called_once_with(
            'set_own_profile_avatar',
            {'p_avatar_url': avatar_url},
        )

    @patch('lms_api.workflow_views._authenticated_user')
    def test_tutor_cv_upload_uses_private_owner_scoped_path(self, authenticated_user):
        user_id = str(uuid4())
        client = MagicMock()
        client.table.return_value.select.return_value.eq.return_value.limit.return_value.execute.return_value.data = [
            {'id': user_id, 'role': 'Tutor', 'cv_url': None},
        ]
        authenticated_user.return_value = (
            client,
            {'id': user_id, 'role': 'Tutor'},
        )

        response = self.client.post(
            '/api/me/tutor-cv/',
            {'file': SimpleUploadedFile('curriculum-vitae.pdf', b'%PDF-1.7\ncv')},
        )

        self.assertEqual(response.status_code, 201)
        path = response.json()['cv']['path']
        self.assertTrue(path.startswith(f'{user_id}/'))
        self.assertTrue(path.endswith('.pdf'))
        client.storage.from_.return_value.upload.assert_called_once()
        client.rpc.assert_called_once_with(
            'set_own_tutor_cv',
            {'p_cv_reference': path},
        )

    @patch('lms_api.workflow_views._authenticated_user')
    def test_tutor_cannot_request_another_tutors_cv(self, authenticated_user):
        client = MagicMock()
        authenticated_user.return_value = (
            client,
            {'id': str(uuid4()), 'role': 'Tutor'},
        )

        response = self.client.get(
            f'/api/me/tutor-cv/?tutor_id={uuid4()}',
        )

        self.assertEqual(response.status_code, 403)

    @patch('lms_api.workflow_views._authenticated_user')
    def test_profile_image_upload_rejects_unsupported_file_types(self, authenticated_user):
        client = MagicMock()
        authenticated_user.return_value = (
            client,
            {'id': str(uuid4()), 'role': 'Student'},
        )

        response = self.client.post(
            '/api/uploads/profile-image/',
            {'file': SimpleUploadedFile('avatar.svg', b'<svg/>')},
        )

        self.assertEqual(response.status_code, 415)
        client.storage.from_.assert_not_called()

    @patch('lms_api.workflow_views._require_course_staff')
    @patch('lms_api.workflow_views._course_for_module')
    @patch('lms_api.workflow_views._authenticated_user')
    def test_course_staff_can_upload_module_resource(
        self,
        authenticated_user,
        course_for_module,
        require_course_staff,
    ):
        module_id, course_id = str(uuid4()), str(uuid4())
        client = MagicMock()
        client.storage.from_.return_value.create_signed_url.return_value = {
            'signedURL': 'https://example.test/signed',
            'signedUrl': 'https://example.test/signed',
        }
        authenticated_user.return_value = (
            client,
            {'id': str(uuid4()), 'role': 'Tutor'},
        )
        course_for_module.return_value = course_id

        response = self.client.post(
            f'/api/modules/{module_id}/resources/',
            {'file': SimpleUploadedFile('slides.PPTX', b'pptx-bytes')},
        )

        self.assertEqual(response.status_code, 201)
        path = response.json()['path']
        self.assertRegex(path, rf'^{course_id}/{module_id}/[0-9a-f]{{32}}\.pptx$')
        self.assertEqual(response.json()['signed_url'], 'https://example.test/signed')
        self.assertEqual(response.json()['expires_in'], 3600)
        client.storage.from_.return_value.upload.assert_called_once()
        require_course_staff.assert_called_once()

    @patch('lms_api.workflow_views._require_enrollment')
    @patch('lms_api.workflow_views._course_for_module')
    @patch('lms_api.workflow_views._authenticated_user')
    def test_resource_signed_url_requires_path_for_the_requested_module(
        self,
        authenticated_user,
        course_for_module,
        require_enrollment,
    ):
        module_id, course_id, other_course_id = str(uuid4()), str(uuid4()), str(uuid4())
        client = MagicMock()
        client.storage.from_.return_value.create_signed_url.return_value = {
            'signedURL': 'https://example.test/signed',
            'signedUrl': 'https://example.test/signed',
        }
        authenticated_user.return_value = (
            client,
            {'id': str(uuid4()), 'role': 'Student'},
        )
        course_for_module.return_value = course_id

        response = self.client.post(
            f'/api/modules/{module_id}/resources/signed-url/',
            data={
                'path': f'{other_course_id}/{module_id}/{"a" * 32}.pdf',
            },
            content_type='application/json',
        )

        self.assertEqual(response.status_code, 400)
        require_enrollment.assert_called_once()
        client.storage.from_.assert_not_called()

    @patch('lms_api.workflow_views._require_enrollment')
    @patch('lms_api.workflow_views._course_for_module')
    @patch('lms_api.workflow_views._authenticated_user')
    def test_enrolled_student_can_get_module_resource_signed_url(
        self,
        authenticated_user,
        course_for_module,
        require_enrollment,
    ):
        module_id, course_id = str(uuid4()), str(uuid4())
        path = f'{course_id}/{module_id}/{"b" * 32}.pdf'
        client = MagicMock()
        client.storage.from_.return_value.create_signed_url.return_value = {
            'signedURL': 'https://example.test/signed',
            'signedUrl': 'https://example.test/signed',
        }
        authenticated_user.return_value = (
            client,
            {'id': str(uuid4()), 'role': 'Student'},
        )
        course_for_module.return_value = course_id

        response = self.client.post(
            f'/api/modules/{module_id}/resources/signed-url/',
            data={'path': path},
            content_type='application/json',
        )

        self.assertEqual(response.status_code, 200)
        self.assertEqual(
            response.json(),
            {'signed_url': 'https://example.test/signed', 'expires_in': 3600},
        )
        require_enrollment.assert_called_once()
        client.storage.from_.return_value.create_signed_url.assert_called_once_with(
            path,
            3600,
        )

    @patch('lms_api.workflow_views._require_course_staff')
    @patch('lms_api.workflow_views._authenticated_user')
    def test_course_staff_thumbnail_upload_updates_course(
        self,
        authenticated_user,
        require_course_staff,
    ):
        course_id = str(uuid4())
        thumbnail_url = (
            'https://example.supabase.co/storage/v1/object/public/'
            'Course_Thumbnails/thumbnail.png'
        )
        course = {
            'id': course_id,
            'title': 'Python',
            'thumbnail_url': thumbnail_url,
        }
        client = MagicMock()
        bucket = client.storage.from_.return_value
        bucket.get_public_url.return_value = thumbnail_url
        client.table.return_value.update.return_value.eq.return_value.select.return_value.execute.return_value.data = [
            course,
        ]
        authenticated_user.return_value = (
            client,
            {'id': str(uuid4()), 'role': 'Tutor'},
        )

        response = self.client.post(
            f'/api/courses/{course_id}/thumbnail/',
            {'file': SimpleUploadedFile('cover.png', b'image-bytes')},
        )

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json(), {'course': course})
        bucket.upload.assert_called_once()
        client.table.assert_called_once_with('course')
        require_course_staff.assert_called_once()

    @patch('lms_api.views.get_supabase_client')
    def test_student_cannot_create_course(self, get_client):
        user_id = str(uuid4())
        query = MagicMock()
        query.select.return_value = query
        query.eq.return_value = query
        query.maybe_single.return_value = query
        query.execute.return_value = SimpleNamespace(data={
            'id': user_id,
            'role': 'Student',
        })
        client = SimpleNamespace(
            rpc=MagicMock(return_value=SimpleNamespace(
                execute=lambda: SimpleNamespace(data={
                    'id': user_id,
                    'role': 'Student',
                }),
            )),
            table=MagicMock(return_value=query),
        )
        get_client.return_value = client

        response = self.client.post(
            '/api/courses/',
            data={'title': 'Intro', 'slug': 'intro'},
            content_type='application/json',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 403)
        self.assertEqual(response.json(), {
            'error': 'You do not have permission to perform this action.',
        })
        client.rpc.assert_called_once_with('get_current_lms_profile', get=True)

    @patch('lms_api.views._authenticated_user')
    def test_admin_can_create_an_lms_course(self, authenticated_user):
        admin_id = str(uuid4())
        created_course = {'id': str(uuid4()), 'title': 'Intro', 'status': 'Draft'}
        client = MagicMock()
        client.table.return_value.insert.return_value.execute.return_value.data = [
            created_course,
        ]
        authenticated_user.return_value = (client, {'id': admin_id, 'role': 'Admin'})

        response = self.client.post(
            '/api/courses/',
            data={
                'title': 'Intro',
                'slug': 'intro',
                'summary': 'Introduction',
                'description': 'A course introduction.',
                'level': 'General',
            },
            content_type='application/json',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 201)
        self.assertEqual(response.json(), {'course': created_course})
        record = client.table.return_value.insert.call_args.args[0]
        self.assertEqual(record['instructor_id'], admin_id)
        self.assertEqual(record['status'], 'Draft')

    @patch('lms_api.views._authenticated_user')
    def test_tutor_publish_request_enters_admin_approval_queue(self, authenticated_user):
        tutor_id = str(uuid4())
        course_id = str(uuid4())
        created_course = {
            'id': course_id,
            'title': 'Intro',
            'status': 'Draft',
        }
        client = MagicMock()
        client.table.return_value.insert.return_value.execute.return_value.data = [
            created_course,
        ]
        client.rpc.return_value.execute.return_value.data = {
            'course': {'id': course_id, 'title': 'Intro', 'status': 'Pending Approval'},
            'review': {'action': 'submitted'},
        }
        authenticated_user.return_value = (client, {'id': tutor_id, 'role': 'Tutor'})

        response = self.client.post(
            '/api/courses/',
            data={
                'title': 'Intro',
                'slug': 'intro',
                'summary': 'Introduction',
                'description': 'A course introduction.',
                'level': 'General',
                'status': 'Published',
            },
            content_type='application/json',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 201)
        record = client.table.return_value.insert.call_args.args[0]
        self.assertEqual(record['status'], 'Draft')
        client.rpc.assert_called_once_with(
            'record_course_review',
            {
                'p_course_id': record['id'],
                'p_action': 'submit',
                'p_rubric': {},
                'p_feedback': None,
            },
        )
        self.assertEqual(response.json()['course']['status'], 'Pending Approval')

    @patch('lms_api.views._authenticated_user')
    def test_tutor_cannot_set_pending_status_without_review_submission(self, authenticated_user):
        client = MagicMock()
        authenticated_user.return_value = (client, {'id': str(uuid4()), 'role': 'Tutor'})

        response = self.client.post(
            '/api/courses/',
            data={
                'title': 'Intro',
                'slug': 'intro',
                'summary': 'Introduction',
                'description': 'A course introduction.',
                'level': 'General',
                'status': 'Pending Approval',
            },
            content_type='application/json',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 400)
        self.assertEqual(
            response.json(),
            {'error': 'Submit the course through the review workflow.'},
        )
        client.table.assert_not_called()

    @patch('lms_api.views._authenticated_user')
    def test_tutor_can_delete_course_by_id(self, authenticated_user):
        course_id = str(uuid4())
        client = MagicMock()
        client.rpc.return_value.execute.return_value.data = {
            'deleted': True,
            'course_id': course_id,
        }
        authenticated_user.return_value = (
            client,
            {'id': str(uuid4()), 'role': 'Tutor'},
        )

        response = self.client.delete(
            f'/api/courses/{course_id}/',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json(), {'deleted': True, 'course_id': course_id})
        client.rpc.assert_called_once_with(
            'delete_lms_course',
            {'p_course_id': course_id},
        )

    @patch('lms_api.views._authenticated_user')
    def test_non_staff_cannot_delete_course(self, authenticated_user):
        client = MagicMock()
        authenticated_user.return_value = (
            client,
            {'id': str(uuid4()), 'role': 'Student'},
        )

        response = self.client.delete(
            f'/api/courses/{uuid4()}/',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 403)
        client.rpc.assert_not_called()

    @patch('lms_api.views._authenticated_user')
    def test_course_delete_denies_non_owner_tutor(self, authenticated_user):
        client = MagicMock()
        client.rpc.return_value.execute.side_effect = APIError({
            'code': '42501',
            'message': 'Only the assigned tutor can delete this course.',
        })
        authenticated_user.return_value = (
            client,
            {'id': str(uuid4()), 'role': 'Tutor'},
        )

        response = self.client.delete(
            f'/api/courses/{uuid4()}/',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 403)

    @patch('lms_api.views._authenticated_user')
    def test_course_delete_preserves_history(self, authenticated_user):
        client = MagicMock()
        client.rpc.return_value.execute.side_effect = APIError({
            'code': 'P0001',
            'message': (
                'Courses with enrollment, payment, certificate, or review history '
                'cannot be deleted.'
            ),
        })
        authenticated_user.return_value = (
            client,
            {'id': str(uuid4()), 'role': 'Tutor'},
        )

        response = self.client.delete(
            f'/api/courses/{uuid4()}/',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 409)
        self.assertIn('history cannot be deleted', response.json()['error'])

    @patch('lms_api.views._authenticated_user')
    def test_admin_can_create_a_published_course_without_pending_approval(
        self,
        authenticated_user,
    ):
        admin_id = str(uuid4())
        created_course = {
            'id': str(uuid4()),
            'title': 'Intro',
            'status': 'Published',
        }
        client = MagicMock()
        client.table.return_value.insert.return_value.execute.return_value.data = [
            created_course,
        ]
        authenticated_user.return_value = (client, {'id': admin_id, 'role': 'Admin'})

        response = self.client.post(
            '/api/courses/',
            data={
                'title': 'Intro',
                'slug': 'intro',
                'summary': 'Introduction',
                'description': 'A course introduction.',
                'level': 'General',
                'status': 'Published',
            },
            content_type='application/json',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 201)
        record = client.table.return_value.insert.call_args.args[0]
        self.assertEqual(record['status'], 'Published')
        self.assertEqual(response.json()['course']['status'], 'Published')

    @patch('lms_api.views._authenticated_user')
    def test_tutor_republishing_previously_approved_course_does_not_require_review(
        self,
        authenticated_user,
    ):
        course_id = str(uuid4())
        client = MagicMock()
        client.rpc.return_value.execute.return_value.data = {
            'course': {'id': course_id, 'status': 'Published'},
            'review': None,
        }
        authenticated_user.return_value = (client, {'id': str(uuid4()), 'role': 'Tutor'})

        response = self.client.patch(
            f'/api/courses/{course_id}/',
            data={'status': 'Published'},
            content_type='application/json',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 200)
        client.table.return_value.update.assert_not_called()
        client.rpc.assert_called_once_with(
            'record_course_review',
            {
                'p_course_id': course_id,
                'p_action': 'submit',
                'p_rubric': {},
                'p_feedback': None,
            },
        )
        self.assertEqual(response.json()['course']['status'], 'Published')

    @patch('lms_api.views._authenticated_user')
    def test_tutor_can_edit_course_while_pending_approval(self, authenticated_user):
        course_id = str(uuid4())
        query = MagicMock()
        query.update.return_value = query
        query.eq.return_value = query
        query.select.return_value = query
        query.execute.return_value = SimpleNamespace(
            data=[{'id': course_id, 'description': 'Updated course content.', 'status': 'Pending Approval'}],
        )
        client = MagicMock()
        client.table.return_value = query
        authenticated_user.return_value = (client, {'id': str(uuid4()), 'role': 'Tutor'})

        response = self.client.patch(
            f'/api/courses/{course_id}/',
            data={'description': 'Updated course content.'},
            content_type='application/json',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json()['course']['status'], 'Pending Approval')
        query.update.assert_called_once()
        client.rpc.assert_not_called()

    @patch('lms_api.views._authenticated_user')
    def test_tutor_can_submit_owned_course_for_review(self, authenticated_user):
        tutor_id = str(uuid4())
        course_id = str(uuid4())
        query = MagicMock()
        query.select.return_value = query
        query.eq.return_value = query
        query.maybe_single.return_value = query
        query.execute.return_value = SimpleNamespace(
            data={'id': course_id, 'instructor_id': tutor_id, 'status': 'Draft'},
        )
        client = MagicMock()
        client.table.return_value = query
        client.rpc.return_value.execute.return_value.data = {
            'course': {'id': course_id, 'status': 'Pending Approval'},
            'review': {'action': 'submitted'},
        }
        authenticated_user.return_value = (client, {'id': tutor_id, 'role': 'Tutor'})

        response = self.client.post(
            f'/api/courses/{course_id}/reviews/',
            data={'action': 'submit'},
            content_type='application/json',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 200)
        client.rpc.assert_called_once_with(
            'record_course_review',
            {
                'p_course_id': course_id,
                'p_action': 'submit',
                'p_rubric': {},
                'p_feedback': None,
            },
        )
        self.assertEqual(response.json()['course']['status'], 'Pending Approval')

    @patch('lms_api.views._authenticated_user')
    def test_admin_can_approve_without_a_rubric(self, authenticated_user):
        admin_id = str(uuid4())
        course_id = str(uuid4())
        query = MagicMock()
        query.select.return_value = query
        query.eq.return_value = query
        query.maybe_single.return_value = query
        query.execute.return_value = SimpleNamespace(
            data={'id': course_id, 'instructor_id': str(uuid4()), 'status': 'Pending Approval'},
        )
        client = MagicMock()
        client.table.return_value = query
        client.rpc.return_value.execute.return_value.data = {
            'course': {'id': course_id, 'status': 'Published'},
            'review': {'action': 'approved', 'rubric': {}},
        }
        authenticated_user.return_value = (client, {'id': admin_id, 'role': 'Admin'})

        response = self.client.post(
            f'/api/courses/{course_id}/reviews/',
            data={'action': 'approve'},
            content_type='application/json',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 200)
        client.rpc.assert_called_once_with(
            'record_course_review',
            {
                'p_course_id': course_id,
                'p_action': 'approve',
                'p_rubric': {},
                'p_feedback': None,
            },
        )
        self.assertEqual(response.json()['course']['status'], 'Published')

    @patch('lms_api.views._authenticated_user')
    def test_admin_can_approve_with_a_complete_rubric(self, authenticated_user):
        admin_id = str(uuid4())
        course_id = str(uuid4())
        query = MagicMock()
        query.select.return_value = query
        query.eq.return_value = query
        query.maybe_single.return_value = query
        query.execute.return_value = SimpleNamespace(
            data={'id': course_id, 'instructor_id': str(uuid4()), 'status': 'Pending Approval'},
        )
        client = MagicMock()
        client.table.return_value = query
        client.rpc.return_value.execute.return_value.data = {
            'course': {'id': course_id, 'status': 'Published'},
            'review': {'action': 'approved'},
        }
        authenticated_user.return_value = (client, {'id': admin_id, 'role': 'Admin'})
        rubric = {
            'learning_outcomes': True,
            'curriculum_quality': True,
            'assessment_alignment': True,
            'accessibility': True,
            'pricing_and_metadata': True,
        }

        response = self.client.post(
            f'/api/courses/{course_id}/reviews/',
            data={'action': 'approve', 'rubric': rubric},
            content_type='application/json',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 200)
        client.rpc.assert_called_once_with(
            'record_course_review',
            {
                'p_course_id': course_id,
                'p_action': 'approve',
                'p_rubric': rubric,
                'p_feedback': None,
            },
        )
        self.assertEqual(response.json()['course']['status'], 'Published')

    @patch('lms_api.views._authenticated_user')
    def test_admin_must_provide_feedback_when_requesting_changes(self, authenticated_user):
        course_id = str(uuid4())
        query = MagicMock()
        query.select.return_value = query
        query.eq.return_value = query
        query.maybe_single.return_value = query
        query.execute.return_value = SimpleNamespace(
            data={'id': course_id, 'instructor_id': str(uuid4()), 'status': 'Pending Approval'},
        )
        client = MagicMock()
        client.table.return_value = query
        authenticated_user.return_value = (client, {'id': str(uuid4()), 'role': 'Admin'})

        response = self.client.post(
            f'/api/courses/{course_id}/reviews/',
            data={'action': 'request_changes', 'feedback': '   '},
            content_type='application/json',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 400)
        self.assertEqual(
            response.json(),
            {'error': 'Feedback is required when requesting changes.'},
        )
        client.rpc.assert_not_called()

    @patch('lms_api.views._authenticated_user')
    def test_non_owner_tutor_cannot_read_course_review_history(self, authenticated_user):
        course_id = str(uuid4())
        query = MagicMock()
        query.select.return_value = query
        query.eq.return_value = query
        query.maybe_single.return_value = query
        query.execute.return_value = SimpleNamespace(
            data={'id': course_id, 'instructor_id': str(uuid4()), 'status': 'Draft'},
        )
        client = MagicMock()
        client.table.return_value = query
        authenticated_user.return_value = (client, {'id': str(uuid4()), 'role': 'Tutor'})

        response = self.client.get(
            f'/api/courses/{course_id}/reviews/',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 403)
        client.table.assert_called_once_with('course')

    @patch('lms_api.views.get_supabase_client')
    def test_admin_course_list_includes_drafts(self, get_client):
        courses = [
            {'id': str(uuid4()), 'status': 'Published'},
            {'id': str(uuid4()), 'status': 'Draft'},
        ]
        client = MagicMock()
        client.table.return_value.select.return_value.order.return_value.limit.return_value.execute.return_value.data = courses
        client.rpc.return_value.execute.return_value.data = []
        get_client.return_value = client

        response = self.client.get('/api/courses/', HTTP_AUTHORIZATION='Bearer test-token')

        self.assertEqual(response.status_code, 200)
        results = response.json()['results']
        self.assertEqual(
            {(course['id'], course['status']) for course in results},
            {(course['id'], course['status']) for course in courses},
        )
        self.assertTrue(all(course['avg_rating'] == 0 for course in results))
        client.table.return_value.select.return_value.eq.assert_not_called()
        get_client.assert_called_once_with('test-token')

    @patch('lms_api.views.get_supabase_client')
    def test_tutor_course_list_uses_rls_and_requested_statuses(
        self,
        get_client,
    ):
        tutor_id = str(uuid4())
        courses = [
            {'id': str(uuid4()), 'instructor_id': tutor_id, 'status': 'Draft'},
        ]
        course_query = MagicMock()
        course_query.select.return_value = course_query
        course_query.eq.return_value = course_query
        course_query.in_.return_value = course_query
        course_query.order.return_value = course_query
        course_query.limit.return_value = course_query
        course_query.execute.return_value = SimpleNamespace(data=courses)
        client = MagicMock()
        client.table.return_value = course_query
        client.rpc.return_value.execute.return_value.data = []
        get_client.return_value = client

        response = self.client.get(
            '/api/courses/?status=Draft%7CPublished%7CCancelled',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response['Cache-Control'], 'private, no-store')
        self.assertEqual(response.json()['results'][0]['id'], courses[0]['id'])
        course_query.eq.assert_not_called()
        course_query.in_.assert_called_once_with(
            'status',
            ['Draft', 'Published', 'Cancelled'],
        )

    @patch('lms_api.views.get_supabase_client')
    def test_public_course_list_remains_published_only(self, get_client):
        courses = [{'id': str(uuid4()), 'status': 'Published'}]
        client = MagicMock()
        client.table.return_value.select.return_value.order.return_value.limit.return_value.execute.return_value.data = courses
        client.rpc.return_value.execute.return_value.data = []
        get_client.return_value = client

        response = self.client.get('/api/courses/')

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response['Cache-Control'], 'public, max-age=5, must-revalidate')
        self.assertIn('Authorization', response['Vary'])
        results = response.json()['results']
        self.assertEqual(
            {(course['id'], course['status']) for course in results},
            {(course['id'], course['status']) for course in courses},
        )
        client.table.return_value.select.return_value.eq.assert_not_called()

    def test_health_does_not_require_supabase_configuration(self):
        response = self.client.get('/api/health/')

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json(), {
            'status': 'ok',
            'component': 'django',
            'supabase': 'not_checked',
        })

    @patch('lms_api.views.get_supabase_client')
    def test_readiness_reports_ready_supabase(self, get_client):
        client = MagicMock()
        client.table.return_value.select.return_value.limit.return_value.execute.return_value = SimpleNamespace(
            data=[{'id': str(uuid4())}]
        )
        get_client.return_value = client

        response = self.client.get('/api/ready/')

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json(), {
            'status': 'ready',
            'component': 'django-supabase',
        })

    @patch('lms_api.views.get_supabase_client')
    def test_readiness_reports_unconfigured_supabase(self, get_client):
        get_client.side_effect = SupabaseConfigurationError('missing')

        response = self.client.get('/api/ready/')

        self.assertEqual(response.status_code, 503)
        self.assertEqual(response.json(), {
            'status': 'not_ready',
            'component': 'supabase',
        })

    def test_unsupported_method_returns_json(self):
        response = self.client.post('/api/health/')

        self.assertEqual(response.status_code, 405)
        self.assertEqual(response.json(), {'error': 'Method not allowed.'})
        self.assertEqual(response.headers['Allow'], 'GET')

    @patch('lms_api.views.get_supabase_client')
    def test_tutor_enrollment_list_is_limited_to_owned_courses(self, get_client):
        user_id, course_id = str(uuid4()), str(uuid4())

        def query(data):
            result = MagicMock()
            result.select.return_value = result
            result.eq.return_value = result
            result.in_.return_value = result
            result.order.return_value = result
            result.maybe_single.return_value = result
            result.range.return_value = result
            result.execute.return_value = SimpleNamespace(data=data, count=len(data))
            return result

        course_query = query([{'id': course_id}])
        now = timezone.now()
        enrollment_rows = [{
            'id': str(uuid4()),
            'user_id': str(uuid4()),
            'course_id': course_id,
            'created_at': now.isoformat(),
            'updated_at': now.isoformat(),
            'completed_at': None,
            'attempt_number': 1,
            'starts_at': now.isoformat(),
            'timeframe_days': 30,
            'weekly_plan_snapshot': [],
            'expires_at': (now + timedelta(days=60)).isoformat(),
            'progress_snapshot': [],
        }]
        enrollment_query = query(enrollment_rows)
        queries = {
            'course': course_query,
            'enrollment': enrollment_query,
        }
        client = MagicMock()
        client.rpc.return_value.execute.return_value.data = {
            'id': user_id,
            'role': 'Tutor',
        }
        client.table.side_effect = lambda table_name: queries[table_name]
        get_client.return_value = client

        response = self.client.get(
            '/api/enrollments/',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 200)
        result = response.json()['results'][0]
        self.assertEqual(result['id'], enrollment_rows[0]['id'])
        self.assertEqual(result['status'], 'Active')
        self.assertEqual(result['weekly_plan'], [])
        self.assertEqual(result['completed_task_ids'], [])
        course_query.eq.assert_called_once_with('instructor_id', user_id)
        enrollment_query.in_.assert_called_once_with('course_id', [course_id])

    @patch('lms_api.views._authenticated_user')
    def test_tutor_enrollment_list_includes_their_own_learner_enrollment(
        self,
        authenticated_user,
    ):
        tutor_id, managed_course_id, learner_course_id = (
            str(uuid4()), str(uuid4()), str(uuid4()),
        )
        now = timezone.now()
        common = {
            'created_at': now.isoformat(),
            'updated_at': now.isoformat(),
            'completed_at': None,
            'attempt_number': 1,
            'starts_at': now.isoformat(),
            'timeframe_days': 30,
            'weekly_plan_snapshot': [],
            'expires_at': (now + timedelta(days=60)).isoformat(),
        }
        managed_enrollment = {
            **common,
            'id': str(uuid4()),
            'user_id': str(uuid4()),
            'course_id': managed_course_id,
        }
        learner_enrollment = {
            **common,
            'id': str(uuid4()),
            'user_id': tutor_id,
            'course_id': learner_course_id,
        }
        tables = {
            'course': [{'id': managed_course_id, 'instructor_id': tutor_id}],
            'enrollment': [managed_enrollment, learner_enrollment],
            'enrollment_weekly_task_progress': [],
        }
        client = SimpleNamespace(table=lambda table: FakePostgrestQuery(tables[table]))
        authenticated_user.return_value = (client, {'id': tutor_id, 'role': 'Tutor'})

        response = self.client.get('/api/enrollments/')

        self.assertEqual(response.status_code, 200)
        results = response.json()['results']
        self.assertEqual(
            {row['id'] for row in results},
            {managed_enrollment['id'], learner_enrollment['id']},
        )

    @patch('lms_api.workflow_views._require_enrollment')
    @patch('lms_api.workflow_views._get_one')
    def test_tutor_can_learn_only_from_another_tutors_published_course(
        self,
        get_one,
        require_enrollment,
    ):
        tutor_id, course_id = str(uuid4()), str(uuid4())
        client = MagicMock()
        profile = {'id': tutor_id, 'role': 'Tutor'}
        enrollment = {'id': str(uuid4()), 'course_id': course_id}
        get_one.return_value = {
            'id': course_id,
            'instructor_id': str(uuid4()),
            'status': 'Published',
        }
        require_enrollment.return_value = enrollment

        self.assertEqual(
            _require_course_learner(client, profile, course_id),
            enrollment,
        )
        require_enrollment.assert_called_once_with(client, profile, course_id)

        for course in (
            {'id': course_id, 'instructor_id': tutor_id, 'status': 'Published'},
            {'id': course_id, 'instructor_id': str(uuid4()), 'status': 'Draft'},
        ):
            with self.subTest(course=course):
                get_one.return_value = course
                require_enrollment.reset_mock()
                with self.assertRaises(ApiProblem) as error:
                    _require_course_learner(client, profile, course_id)
                self.assertEqual(error.exception.status, 403)
                require_enrollment.assert_not_called()

    @patch('lms_api.workflow_views._require_enrollment')
    @patch('lms_api.workflow_views._get_one')
    def test_admin_can_learn_any_published_course(
        self,
        get_one,
        require_enrollment,
    ):
        admin_id, course_id = str(uuid4()), str(uuid4())
        client = MagicMock()
        profile = {'id': admin_id, 'role': 'Admin'}
        enrollment = {'id': str(uuid4()), 'course_id': course_id}
        get_one.return_value = {
            'id': course_id,
            'instructor_id': admin_id,
            'status': 'Published',
        }
        require_enrollment.return_value = enrollment

        self.assertEqual(
            _require_course_learner(client, profile, course_id),
            enrollment,
        )
        require_enrollment.assert_called_once_with(client, profile, course_id)

        get_one.return_value['status'] = 'Draft'
        require_enrollment.reset_mock()
        with self.assertRaises(ApiProblem) as error:
            _require_course_learner(client, profile, course_id)
        self.assertEqual(error.exception.status, 403)
        require_enrollment.assert_not_called()

    @patch('lms_api.views._authenticated_user')
    def test_tutor_can_request_a_learner_enrollment(self, authenticated_user):
        user_id, course_id = str(uuid4()), str(uuid4())
        enrollment = {
            'id': str(uuid4()),
            'user_id': user_id,
            'course_id': course_id,
        }
        client = MagicMock()
        client.rpc.return_value.execute.return_value.data = enrollment
        authenticated_user.return_value = (client, {'id': user_id, 'role': 'Tutor'})

        response = self.client.post(
            '/api/enrollments/',
            data={'course_id': course_id},
            content_type='application/json',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 201)
        self.assertEqual(response.json()['enrollment'], enrollment)
        client.rpc.assert_called_once_with(
            'create_lms_enrollment',
            {'p_course_id': course_id},
        )

    @patch('lms_api.views._authenticated_user')
    def test_admin_can_request_a_learner_enrollment(self, authenticated_user):
        user_id, course_id = str(uuid4()), str(uuid4())
        enrollment = {
            'id': str(uuid4()),
            'user_id': user_id,
            'course_id': course_id,
        }
        client = MagicMock()
        client.rpc.return_value.execute.return_value.data = enrollment
        authenticated_user.return_value = (client, {'id': user_id, 'role': 'Admin'})

        response = self.client.post(
            '/api/enrollments/',
            data={'course_id': course_id},
            content_type='application/json',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 201)
        self.assertEqual(response.json()['enrollment'], enrollment)
        client.rpc.assert_called_once_with(
            'create_lms_enrollment',
            {'p_course_id': course_id},
        )

    @patch('lms_api.views._authenticated_user')
    def test_enrolled_learner_withdraws_after_submission_file_cleanup(
        self,
        authenticated_user,
    ):
        user_id = str(uuid4())
        enrollment_id = str(uuid4())
        withdrawn = {
            'id': enrollment_id,
            'withdrawn_at': timezone.now().isoformat(),
        }
        client = MagicMock()
        client.rpc.return_value.execute.return_value.data = withdrawn
        authenticated_user.return_value = (client, {'id': user_id, 'role': 'Student'})
        paths = [f'{user_id}/assignment/{uuid4().hex}.pdf']

        with (
            patch(
                'lms_api.views._course_submission_storage_paths',
                return_value=paths,
            ) as get_storage_paths,
            patch('lms_api.views._remove_course_submission_files') as remove_files,
        ):
            response = self.client.post(
                f'/api/enrollments/{enrollment_id}/withdraw/',
                content_type='application/json',
                HTTP_AUTHORIZATION='Bearer test-token',
            )

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json(), {'enrollment': withdrawn})
        get_storage_paths.assert_called_once_with(client, user_id, enrollment_id)
        remove_files.assert_called_once_with(client, paths)
        client.rpc.assert_called_once_with(
            'withdraw_lms_enrollment',
            {'p_enrollment_id': enrollment_id},
        )

    @patch('lms_api.views._authenticated_user')
    def test_withdrawal_does_not_call_rpc_when_submission_cleanup_fails(
        self,
        authenticated_user,
    ):
        user_id = str(uuid4())
        enrollment_id = str(uuid4())
        client = MagicMock()
        authenticated_user.return_value = (client, {'id': user_id, 'role': 'Student'})
        cleanup_error = 'Assignment submissions could not be removed.'

        with (
            patch(
                'lms_api.views._course_submission_storage_paths',
                return_value=[f'{user_id}/assignment/{uuid4().hex}.pdf'],
            ),
            patch(
                'lms_api.views._remove_course_submission_files',
                side_effect=ApiProblem(502, cleanup_error),
            ),
        ):
            response = self.client.post(
                f'/api/enrollments/{enrollment_id}/withdraw/',
                content_type='application/json',
                HTTP_AUTHORIZATION='Bearer test-token',
            )

        self.assertEqual(response.status_code, 502)
        self.assertEqual(response.json(), {'error': cleanup_error})
        client.rpc.assert_not_called()

    def test_course_submission_storage_paths_only_returns_owned_storage_keys(self):
        user_id = str(uuid4())
        course_id = str(uuid4())
        module_id = str(uuid4())
        enrollment_id = str(uuid4())
        enrollment_query, newer_query, module_query, submission_query = [
            MagicMock() for _ in range(4)
        ]
        for query in (enrollment_query, newer_query, module_query, submission_query):
            query.select.return_value = query
            query.eq.return_value = query
            query.maybe_single.return_value = query
            query.gt.return_value = query
            query.limit.return_value = query
            query.in_.return_value = query
        enrollment_query.execute.return_value = SimpleNamespace(data={
            'course_id': course_id,
            'attempt_number': 1,
            'withdrawn_at': None,
        })
        newer_query.execute.return_value = SimpleNamespace(data=[])
        module_query.execute.return_value = SimpleNamespace(data=[{'id': module_id}])
        own_path = f'{user_id}/{uuid4()}/{uuid4().hex}.pdf'
        submission_query.execute.return_value = SimpleNamespace(data=[
            {'upload_url': own_path},
            {'upload_url': f'{uuid4()}/assignment/file.pdf'},
            {'upload_url': 'https://storage.example/file.pdf'},
            {'upload_url': f'{user_id}/../other-user/file.pdf'},
        ])
        client = MagicMock()
        client.table.side_effect = [
            enrollment_query,
            newer_query,
            module_query,
            submission_query,
        ]

        self.assertEqual(
            _course_submission_storage_paths(client, user_id, enrollment_id),
            [own_path],
        )
        client.table.assert_has_calls([
            call('enrollment'),
            call('enrollment'),
            call('module'),
            call('assignment_upload'),
        ])

    @patch('lms_api.views._authenticated_user')
    def test_student_enrollment_list_derives_deadline_status_and_task_checks(
        self,
        authenticated_user,
    ):
        user_id = str(uuid4())
        now = timezone.now()
        task_id = str(uuid4())

        def query(data):
            result = MagicMock()
            result.select.return_value = result
            result.eq.return_value = result
            result.in_.return_value = result
            result.order.return_value = result
            result.range.return_value = result
            result.execute.return_value = SimpleNamespace(data=data, count=len(data))
            return result

        rows = [
            {
                'id': str(uuid4()),
                'user_id': user_id,
                'course_id': str(uuid4()),
                'created_at': now.isoformat(),
                'updated_at': now.isoformat(),
                'completed_at': None,
                'attempt_number': 1,
                'starts_at': (now - timedelta(days=31)).isoformat(),
                'timeframe_days': 30,
                'weekly_plan_snapshot': [{
                    'week_number': 1,
                    'title': 'Week one',
                    'focus': 'Focus',
                    'tasks': [{'id': task_id, 'title': 'Complete task'}],
                }],
                'expires_at': (now + timedelta(days=29)).isoformat(),
                'progress_snapshot': [],
            },
            {
                'id': str(uuid4()),
                'user_id': user_id,
                'course_id': str(uuid4()),
                'created_at': now.isoformat(),
                'updated_at': now.isoformat(),
                'completed_at': None,
                'attempt_number': 1,
                'starts_at': (now - timedelta(days=61)).isoformat(),
                'timeframe_days': 30,
                'weekly_plan_snapshot': [{
                    'week_number': 1,
                    'title': 'Week one',
                    'focus': 'Focus',
                    'tasks': [{'id': task_id, 'title': 'Complete task'}],
                }],
                'expires_at': (now - timedelta(days=1)).isoformat(),
                'progress_snapshot': [],
            },
            {
                'id': str(uuid4()),
                'user_id': user_id,
                'course_id': str(uuid4()),
                'created_at': now.isoformat(),
                'updated_at': now.isoformat(),
                'completed_at': now.isoformat(),
                'attempt_number': 1,
                'starts_at': (now - timedelta(days=5)).isoformat(),
                'timeframe_days': 30,
                'weekly_plan_snapshot': [],
                'expires_at': (now + timedelta(days=55)).isoformat(),
                'progress_snapshot': [],
            },
        ]
        enrollment_query = query(rows)
        task_query = query([{
            'enrollment_id': rows[0]['id'],
            'task_id': task_id,
        }])
        client = MagicMock()
        client.table.side_effect = lambda name: {
            'enrollment': enrollment_query,
            'enrollment_weekly_task_progress': task_query,
        }[name]
        authenticated_user.return_value = (
            client,
            {'id': user_id, 'role': 'Student'},
        )

        response = self.client.get('/api/enrollments/')

        self.assertEqual(response.status_code, 200)
        results = response.json()['results']
        self.assertEqual(
            [row['status'] for row in results],
            ['Extension', 'Expired', 'Completed'],
        )
        self.assertEqual(results[0]['completed_task_ids'], [task_id])
        self.assertEqual(results[0]['weekly_plan'][0]['tasks'][0]['id'], task_id)

    @patch('lms_api.views._authenticated_user')
    def test_student_enrollment_list_releases_weeks_from_enrollment_start(
        self,
        authenticated_user,
    ):
        user_id = str(uuid4())
        now = timezone.now()
        plan = [
            {
                'week_number': week_number,
                'title': f'Week {week_number}',
                'focus': 'Focus',
                'tasks': [],
            }
            for week_number in range(1, 5)
        ]

        def enrollment_row(days_since_start):
            return {
                'id': str(uuid4()),
                'user_id': user_id,
                'course_id': str(uuid4()),
                'created_at': now.isoformat(),
                'updated_at': now.isoformat(),
                'completed_at': None,
                'attempt_number': 1,
                'starts_at': (now - timedelta(days=days_since_start)).isoformat(),
                'timeframe_days': 30,
                'weekly_plan_snapshot': plan,
                'expires_at': (now + timedelta(days=60 - days_since_start)).isoformat(),
                'progress_snapshot': [],
            }

        def query(data):
            result = MagicMock()
            result.select.return_value = result
            result.eq.return_value = result
            result.in_.return_value = result
            result.order.return_value = result
            result.range.return_value = result
            result.execute.return_value = SimpleNamespace(data=data, count=len(data))
            return result

        enrollment_query = query([enrollment_row(8), enrollment_row(1)])
        progress_query = query([])
        client = MagicMock()
        client.table.side_effect = lambda name: {
            'enrollment': enrollment_query,
            'enrollment_weekly_task_progress': progress_query,
        }[name]
        authenticated_user.return_value = (
            client,
            {'id': user_id, 'role': 'Student'},
        )

        response = self.client.get('/api/enrollments/')

        self.assertEqual(response.status_code, 200)
        enrollments = response.json()['results']
        self.assertEqual(
            [
                [week['week_number'] for week in enrollment['weekly_plan']]
                for enrollment in enrollments
            ],
            [[1, 2], [1]],
        )
        self.assertEqual(
            [enrollment['weekly_plan_total_weeks'] for enrollment in enrollments],
            [4, 4],
        )
        self.assertNotIn('weekly_plan_snapshot', enrollments[0])

    @patch('lms_api.views._authenticated_user')
    @patch(
        'lms_api.views._sanitize_weekly_plan_references',
        wraps=_sanitize_weekly_plan_references,
    )
    def test_student_enrollment_list_sanitizes_each_plan_once(
        self,
        sanitize_plan,
        authenticated_user,
    ):
        user_id, course_id = str(uuid4()), str(uuid4())
        now = timezone.now()
        row = {
            'id': str(uuid4()),
            'user_id': user_id,
            'course_id': course_id,
            'created_at': now.isoformat(),
            'updated_at': now.isoformat(),
            'completed_at': None,
            'attempt_number': 1,
            'starts_at': now.isoformat(),
            'timeframe_days': 30,
            'weekly_plan_snapshot': [{
                'week_number': 1,
                'title': 'Week one',
                'focus': 'Focus',
                'tasks': [{'id': str(uuid4()), 'title': 'Complete task'}],
            }],
            'expires_at': (now + timedelta(days=30)).isoformat(),
            'progress_snapshot': [],
        }

        def query(data):
            result = MagicMock()
            result.select.return_value = result
            result.eq.return_value = result
            result.in_.return_value = result
            result.order.return_value = result
            result.range.return_value = result
            result.execute.return_value = SimpleNamespace(data=data, count=len(data))
            return result

        enrollment_query = query([row])
        progress_query = query([])
        client = MagicMock()
        client.table.side_effect = lambda name: {
            'enrollment': enrollment_query,
            'enrollment_weekly_task_progress': progress_query,
        }[name]
        authenticated_user.return_value = (
            client,
            {'id': user_id, 'role': 'Student'},
        )

        response = self.client.get('/api/enrollments/')

        self.assertEqual(response.status_code, 200)
        sanitize_plan.assert_called_once_with(
            client,
            row['weekly_plan_snapshot'],
            course_id,
        )

    def test_weekly_plan_sanitizer_keeps_valid_legacy_lesson_references(self):
        course_id, other_course_id = str(uuid4()), str(uuid4())
        module_id, other_module_id = str(uuid4()), str(uuid4())
        lesson_id, other_lesson_id = str(uuid4()), str(uuid4())
        client = MagicMock()
        client.table.side_effect = lambda name: FakePostgrestQuery({
            'module': [
                {'id': module_id, 'course_id': course_id},
                {'id': other_module_id, 'course_id': other_course_id},
            ],
            'lesson': [
                {'id': lesson_id, 'module_id': module_id},
                {'id': other_lesson_id, 'module_id': other_module_id},
            ],
        }[name])
        plan = [{
            'week_number': 1,
            'title': 'Week one',
            'tasks': [
                {'id': 'valid', 'title': 'Legacy lesson', 'lesson_id': lesson_id},
                {'id': 'foreign', 'title': 'Other course lesson', 'lesson_id': other_lesson_id},
            ],
        }]

        sanitized = _sanitize_weekly_plan_references(client, plan, course_id)

        self.assertEqual(
            sanitized[0]['tasks'],
            [{
                'id': 'valid',
                'title': 'Legacy lesson',
                'lesson_id': lesson_id,
                'module_id': module_id,
            }],
        )

    @patch('lms_api.views._authenticated_user')
    def test_curriculum_weekly_tasks_auto_complete_from_lesson_progress(
        self,
        authenticated_user,
    ):
        user_id, enrollment_id = str(uuid4()), str(uuid4())
        module_one, module_two = str(uuid4()), str(uuid4())
        lesson_one, lesson_two, lesson_three = (
            str(uuid4()), str(uuid4()), str(uuid4())
        )
        lesson_task, module_task, incomplete_module_task, manual_task = (
            str(uuid4()), str(uuid4()), str(uuid4()), str(uuid4())
        )
        now = timezone.now()

        def query(data):
            result = MagicMock()
            result.select.return_value = result
            result.eq.return_value = result
            result.in_.return_value = result
            result.order.return_value = result
            result.range.return_value = result
            result.execute.return_value = SimpleNamespace(data=data, count=len(data))
            return result

        enrollment_query = query([{
            'id': enrollment_id,
            'user_id': user_id,
            'course_id': str(uuid4()),
            'created_at': now.isoformat(),
            'updated_at': now.isoformat(),
            'completed_at': None,
            'attempt_number': 1,
            'starts_at': now.isoformat(),
            'timeframe_days': 14,
            'weekly_plan_snapshot': [{
                'week_number': 1,
                'title': 'Week one',
                'focus': 'Complete lessons',
                'tasks': [
                    {
                        'id': lesson_task,
                        'title': 'Complete lesson one',
                        'module_id': module_one,
                        'lesson_id': lesson_one,
                    },
                    {
                        'id': module_task,
                        'title': 'Complete module one',
                        'module_id': module_one,
                    },
                    {
                        'id': incomplete_module_task,
                        'title': 'Complete module two',
                        'module_id': module_two,
                    },
                    {'id': manual_task, 'title': 'Write a reflection'},
                ],
            }],
            'expires_at': (now + timedelta(days=28)).isoformat(),
            'progress_snapshot': [],
        }])
        task_progress_query = query([{
            'enrollment_id': enrollment_id,
            'task_id': incomplete_module_task,
        }, {
            'enrollment_id': enrollment_id,
            'task_id': manual_task,
        }])
        lesson_query = query([
            {'id': lesson_one, 'module_id': module_one},
            {'id': lesson_two, 'module_id': module_one},
            {'id': lesson_three, 'module_id': module_two},
        ])
        lesson_progress_query = query([
            {'lesson_id': lesson_one, 'completed_at': now.isoformat()},
            {'lesson_id': lesson_two, 'completed_at': now.isoformat()},
            {'lesson_id': lesson_three, 'completed_at': None},
        ])
        module_query = query([
            {'id': module_one},
            {'id': module_two},
        ])
        client = MagicMock()
        client.table.side_effect = lambda name: {
            'enrollment': enrollment_query,
            'enrollment_weekly_task_progress': task_progress_query,
            'module': module_query,
            'lesson': lesson_query,
            'lesson_progress': lesson_progress_query,
        }[name]
        authenticated_user.return_value = (
            client,
            {'id': user_id, 'role': 'Student'},
        )

        response = self.client.get('/api/enrollments/')

        self.assertEqual(response.status_code, 200)
        completed_ids = set(response.json()['results'][0]['completed_task_ids'])
        self.assertEqual(completed_ids, {lesson_task, module_task, manual_task})

    @patch('lms_api.workflow_views._authenticated_user')
    def test_student_can_toggle_a_weekly_plan_task(self, authenticated_user):
        enrollment_id, task_id = str(uuid4()), str(uuid4())
        result = {
            'enrollment_id': enrollment_id,
            'task_id': task_id,
            'completed': True,
            'completed_at': timezone.now().isoformat(),
        }
        client = MagicMock()
        client.rpc.return_value.execute.return_value.data = result
        authenticated_user.return_value = (
            client,
            {'id': str(uuid4()), 'role': 'Student'},
        )

        response = self.client.patch(
            f'/api/enrollments/{enrollment_id}/tasks/{task_id}/',
            data={'completed': True},
            content_type='application/json',
        )

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json(), {'task_progress': result})
        client.rpc.assert_called_once_with(
            'set_lms_weekly_task_progress',
            {
                'p_enrollment_id': enrollment_id,
                'p_task_id': task_id,
                'p_completed': True,
            },
        )

    @patch('lms_api.workflow_views._authenticated_user')
    def test_tutor_students_returns_student_enrollment_fields(self, authenticated_user):
        student_id, course_id = str(uuid4()), str(uuid4())
        rows = [{
            'id': str(uuid4()),
            'user_id': student_id,
            'course_id': course_id,
            'created_at': '2026-11-29T04:00:00+00:00',
            'avatar': 'https://example.test/student.png',
            'first_name': 'Amina',
            'second_name': 'Khan',
            'email': 'amina@example.test',
            'course_title': 'Networking Basics',
            'progress': 50,
        }]
        client = MagicMock()
        client.rpc.return_value.range.return_value.execute.return_value.data = rows
        authenticated_user.return_value = (client, {'id': str(uuid4()), 'role': 'Tutor'})

        response = self.client.get('/api/tutor/students/')

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json(), {'results': rows})
        client.rpc.assert_called_once_with('get_tutor_student_enrollments', get=True)

    @patch('lms_api.workflow_views._authenticated_user')
    def test_tutor_students_rejects_student_role(self, authenticated_user):
        client = MagicMock()
        authenticated_user.return_value = (client, {'id': str(uuid4()), 'role': 'Student'})

        response = self.client.get('/api/tutor/students/')

        self.assertEqual(response.status_code, 403)
        client.rpc.assert_not_called()

    @patch('lms_api.views.get_supabase_client')
    def test_enrollment_uses_authenticated_profile_id(self, get_client):
        user_id = str(uuid4())
        course_id = str(uuid4())

        client = MagicMock()
        profile = {'id': user_id, 'role': 'Student'}
        enrollment = {
            'id': str(uuid4()),
            'user_id': user_id,
            'course_id': course_id,
            'attempt_number': 1,
        }
        client.rpc.side_effect = [
            SimpleNamespace(
                execute=lambda: SimpleNamespace(data=profile),
            ),
            SimpleNamespace(
                execute=lambda: SimpleNamespace(data=enrollment),
            ),
        ]
        get_client.return_value = client

        response = self.client.post(
            '/api/enrollments/',
            data={'course_id': course_id},
            content_type='application/json',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 201)
        self.assertEqual(response.json()['enrollment']['user_id'], user_id)
        client.rpc.assert_any_call('get_current_lms_profile', get=True)
        client.rpc.assert_any_call(
            'create_lms_enrollment',
            {'p_course_id': course_id},
        )

    @patch('lms_api.workflow_views._authenticated_client')
    def test_student_analytics_aggregates_only_the_callers_records(self, authenticated_client):
        analytics = {
            'courses_enrolled': 1,
            'courses_completed': 0,
            'course_progress': [{
                'course': {'id': str(uuid4()), 'title': 'Python', 'slug': 'python'},
                'completion_percent': 50,
                'lessons_total': 2,
                'lessons_completed': 1,
            }],
            'lessons_completed': 1,
            'quiz_attempts': 1,
            'quizzes_passed': 1,
            'quiz_accuracy_percent': 50,
            'xp_total': 5,
            'certificates': [{'id': str(uuid4())}],
            'assignments_total': 3,
            'assignments_completed': 1,
        }
        client = MagicMock()
        client.rpc.return_value.execute.return_value.data = analytics
        authenticated_client.return_value = client

        response = self.client.get(
            '/api/analytics/student/',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json()['analytics'], analytics)
        client.rpc.assert_called_once_with('get_student_lms_analytics', get=True)

    @patch('lms_api.workflow_views._authenticated_client')
    def test_xp_history_returns_exact_aggregate_with_bounded_pagination(
        self,
        authenticated_client,
    ):
        data = {
            'results': [{'id': str(uuid4()), 'points': 5}],
            'total_points': 12500,
            'total_events': 1800,
            'limit': 100,
            'offset': 200,
        }
        client = MagicMock()
        client.rpc.return_value.execute.return_value.data = data
        authenticated_client.return_value = client

        response = self.client.get(
            '/api/xp/?limit=100&offset=200',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json(), data)
        client.rpc.assert_called_once_with(
            'get_lms_xp_summary',
            {'p_limit': 100, 'p_offset': 200},
            get=True,
        )
        client.table.assert_not_called()

    @patch('lms_api.workflow_views._authenticated_client')
    def test_xp_history_rejects_unbounded_limits(self, authenticated_client):
        client = MagicMock()
        authenticated_client.return_value = client

        response = self.client.get(
            '/api/xp/?limit=1001',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 400)
        client.rpc.assert_not_called()

    @patch('lms_api.workflow_views._authenticated_client')
    def test_tutor_analytics_reports_assigned_course_completion(self, authenticated_client):
        analytics = {
            'courses_managed': 1,
            'students_enrolled': 1,
            'course_metrics': [{
                'course': {'id': str(uuid4()), 'title': 'Python', 'slug': 'python'},
                'students_enrolled': 1,
                'students_completed': 0,
                'average_progress_percent': 50,
            }],
        }
        client = MagicMock()
        client.rpc.return_value.execute.return_value.data = analytics
        authenticated_client.return_value = client

        response = self.client.get(
            '/api/analytics/tutor/',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json()['analytics'], analytics)
        client.rpc.assert_called_once_with('get_tutor_lms_analytics', get=True)

    @patch('lms_api.workflow_views._authenticated_client')
    def test_admin_analytics_returns_platform_statistics_and_trends(self, authenticated_client):
        analytics = {
            'statistics': {
                'users': {'total': 4, 'students': 2, 'tutors': 1, 'admins': 1},
                'courses': {'total': 3, 'published': 2, 'draft': 1, 'cancelled': 0},
            },
            'analytics': {
                'monthly_activity': [{
                    'month': '2026-12',
                    'new_users': 1,
                    'new_enrollments': 2,
                    'quiz_attempts': 3,
                    'certificates_issued': 1,
                }],
            },
        }
        client = MagicMock()
        client.rpc.return_value.execute.return_value.data = analytics
        authenticated_client.return_value = client

        response = self.client.get(
            '/api/analytics/admin/',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json(), analytics)
        client.rpc.assert_called_once_with('get_admin_lms_analytics', get=True)

    @patch('lms_api.workflow_views._authenticated_client')
    def test_admin_analytics_rejects_non_admin_users(self, authenticated_client):
        client = MagicMock()
        client.rpc.return_value.execute.side_effect = APIError({
            'code': '42501',
            'message': 'Admin role required',
        })
        authenticated_client.return_value = client

        response = self.client.get(
            '/api/analytics/admin/',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 403)
        client.rpc.assert_called_once_with('get_admin_lms_analytics', get=True)

    @patch('lms_api.workflow_views._authenticated_client')
    def test_admin_at_risk_learner_filters_are_bounded(self, authenticated_client):
        result = {'results': [{
            'enrollment_id': str(uuid4()),
            'risk_reason': 'inactive',
            'progress_percent': 10,
        }]}
        client = MagicMock()
        client.rpc.return_value.execute.return_value.data = result
        authenticated_client.return_value = client

        response = self.client.get(
            '/api/analytics/admin/at-risk-learners/?limit=25&offset=50&inactive_days=21',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json(), result)
        client.rpc.assert_called_once_with(
            'get_admin_lms_at_risk_learners',
            {'p_limit': 25, 'p_offset': 50, 'p_inactive_days': 21},
            get=True,
        )

    @patch('lms_api.workflow_views._authenticated_client')
    def test_admin_course_health_and_pending_work_use_admin_read_models(
        self,
        authenticated_client,
    ):
        client = MagicMock()
        authenticated_client.return_value = client
        client.rpc.return_value.execute.return_value.data = {
            'total': 1,
            'limit': 10,
            'results': [{'course_id': str(uuid4())}],
        }

        course_response = self.client.get(
            '/api/analytics/admin/courses/?limit=10',
            HTTP_AUTHORIZATION='Bearer test-token',
        )
        self.assertEqual(course_response.status_code, 200)
        client.rpc.assert_called_once_with(
            'get_admin_lms_course_health',
            {'p_limit': 10, 'p_offset': 0},
            get=True,
        )

        client.rpc.reset_mock()
        work_response = self.client.get(
            '/api/analytics/admin/pending-work/',
            HTTP_AUTHORIZATION='Bearer test-token',
        )
        self.assertEqual(work_response.status_code, 200)
        client.rpc.assert_called_once_with(
            'get_admin_lms_pending_work',
            {'p_limit': 100, 'p_offset': 0},
            get=True,
        )

    @patch('lms_api.workflow_views._authenticated_client')
    def test_admin_reports_and_audit_logs_use_bounded_admin_read_models(
        self,
        authenticated_client,
    ):
        client = MagicMock()
        client.rpc.return_value.execute.return_value.data = {
            'total': 1,
            'limit': 25,
            'offset': 10,
            'results': [],
        }
        authenticated_client.return_value = client

        tutor_response = self.client.get(
            '/api/analytics/admin/tutors/?limit=25&offset=10',
            HTTP_AUTHORIZATION='Bearer test-token',
        )
        self.assertEqual(tutor_response.status_code, 200)
        client.rpc.assert_called_once_with(
            'get_admin_lms_tutor_report',
            {'p_limit': 25, 'p_offset': 10},
            get=True,
        )

        client.rpc.reset_mock()
        student_response = self.client.get(
            '/api/analytics/admin/students/',
            HTTP_AUTHORIZATION='Bearer test-token',
        )
        self.assertEqual(student_response.status_code, 200)
        client.rpc.assert_called_once_with(
            'get_admin_lms_student_report',
            {'p_limit': 100, 'p_offset': 0},
            get=True,
        )

        client.rpc.reset_mock()
        audit_response = self.client.get(
            '/api/admin/audit-logs/?limit=50&action=user.role_changed&entity_type=users',
            HTTP_AUTHORIZATION='Bearer test-token',
        )
        self.assertEqual(audit_response.status_code, 200)
        client.rpc.assert_called_once_with(
            'get_admin_audit_logs',
            {
                'p_limit': 50,
                'p_offset': 0,
                'p_action': 'user.role_changed',
                'p_entity_type': 'users',
            },
            get=True,
        )

    @patch('lms_api.workflow_views._authenticated_client')
    def test_admin_audit_log_filters_reject_invalid_values(self, authenticated_client):
        client = MagicMock()
        authenticated_client.return_value = client

        response = self.client.get(
            '/api/admin/audit-logs/?entity_type=users%2Csecret',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 400)
        client.rpc.assert_not_called()

    @patch('lms_api.workflow_views._authenticated_client')
    def test_admin_audit_log_can_filter_error_report_changes(self, authenticated_client):
        client = MagicMock()
        client.rpc.return_value.execute.return_value.data = {
            'total': 0,
            'limit': 50,
            'offset': 0,
            'results': [],
        }
        authenticated_client.return_value = client

        response = self.client.get(
            '/api/admin/audit-logs/?entity_type=client_error_reports',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 200)
        client.rpc.assert_called_once_with(
            'get_admin_audit_logs',
            {
                'p_limit': 50,
                'p_offset': 0,
                'p_action': None,
                'p_entity_type': 'client_error_reports',
            },
            get=True,
        )

    @patch('lms_api.workflow_views._authenticated_client')
    def test_admin_analytics_endpoints_reject_bad_limits_and_non_admins(
        self,
        authenticated_client,
    ):
        client = MagicMock()
        authenticated_client.return_value = client

        response = self.client.get(
            '/api/analytics/admin/courses/?limit=501',
            HTTP_AUTHORIZATION='Bearer test-token',
        )
        self.assertEqual(response.status_code, 400)
        client.rpc.assert_not_called()

        response = self.client.get(
            '/api/analytics/admin/pending-work/?limit=0',
            HTTP_AUTHORIZATION='Bearer test-token',
        )
        self.assertEqual(response.status_code, 400)
        client.rpc.assert_not_called()

        response = self.client.get(
            '/api/analytics/admin/courses/?offset=100001',
            HTTP_AUTHORIZATION='Bearer test-token',
        )
        self.assertEqual(response.status_code, 400)
        client.rpc.assert_not_called()

        response = self.client.get(
            '/api/analytics/admin/at-risk-learners/?inactive_days=91',
            HTTP_AUTHORIZATION='Bearer test-token',
        )
        self.assertEqual(response.status_code, 400)
        client.rpc.assert_not_called()

        client.rpc.return_value.execute.side_effect = APIError({
            'code': '42501',
            'message': 'Admin role required',
        })
        response = self.client.get(
            '/api/analytics/admin/pending-work/',
            HTTP_AUTHORIZATION='Bearer test-token',
        )
        self.assertEqual(response.status_code, 403)
        client.rpc.assert_called_once_with('get_admin_lms_pending_work', {
            'p_limit': 100,
            'p_offset': 0,
        }, get=True)

    @patch('lms_api.workflow_views._authenticated_user')
    def test_admin_xp_settings_reads_policy(self, authenticated_user):
        settings = {'results': [
            {'action': 'lesson_completion', 'points': 5},
            {'action': 'course_completion', 'points': 20},
            {'action': 'discussion_post', 'points': 2},
            {'action': 'lesson_comment', 'points': 2},
            {'action': 'assignment_review', 'points': 0},
            {'action': 'quiz_completion', 'points': 0},
        ]}
        client = MagicMock()
        client.rpc.return_value.execute.return_value.data = settings
        authenticated_user.return_value = (client, {'id': str(uuid4()), 'role': 'Admin'})

        response = self.client.get('/api/xp/settings/')

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json(), settings)
        client.rpc.assert_called_once_with('get_admin_lms_xp_settings', get=True)

    @patch('lms_api.workflow_views._authenticated_user')
    def test_admin_can_update_all_xp_action_values(self, authenticated_user):
        settings = {
            'lesson_completion': 5,
            'course_completion': 20,
            'discussion_post': 2,
            'lesson_comment': 2,
            'assignment_review': 0,
            'quiz_completion': 0,
        }
        updated = {'results': [
            {'action': action, 'points': points}
            for action, points in settings.items()
        ]}
        client = MagicMock()
        client.rpc.return_value.execute.return_value.data = updated
        authenticated_user.return_value = (client, {'id': str(uuid4()), 'role': 'Admin'})

        response = self.client.put(
            '/api/xp/settings/',
            data={'settings': settings},
            content_type='application/json',
        )

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json(), updated)
        client.rpc.assert_called_once_with(
            'update_admin_lms_xp_settings',
            {'p_settings': settings},
        )

    @patch('lms_api.workflow_views._authenticated_user')
    def test_xp_settings_reject_invalid_values_and_non_admins(self, authenticated_user):
        client = MagicMock()
        authenticated_user.return_value = (client, {'id': str(uuid4()), 'role': 'Admin'})
        invalid_settings = {
            'lesson_completion': True,
            'course_completion': 20,
            'discussion_post': 2,
            'lesson_comment': 2,
            'assignment_review': 0,
            'quiz_completion': 0,
        }
        response = self.client.put(
            '/api/xp/settings/',
            data={'settings': invalid_settings},
            content_type='application/json',
        )
        self.assertEqual(response.status_code, 400)
        client.rpc.assert_not_called()

        authenticated_user.return_value = (client, {'id': str(uuid4()), 'role': 'Tutor'})
        response = self.client.get('/api/xp/settings/')
        self.assertEqual(response.status_code, 403)
        client.rpc.assert_not_called()

    @patch('lms_api.workflow_views._insert')
    @patch('lms_api.workflow_views._require_course_staff')
    @patch('lms_api.workflow_views._authenticated_user')
    @patch('lms_api.workflow_views._course_for_lesson')
    @patch('lms_api.workflow_views._client')
    def test_quiz_creation_allows_blank_objectives(
        self,
        get_client,
        course_for_lesson,
        authenticated_user,
        require_course_staff,
        insert,
    ):
        lesson_id, course_id, quiz_id = str(uuid4()), str(uuid4()), str(uuid4())
        profile = {'id': str(uuid4()), 'role': 'Tutor'}
        client = MagicMock()
        quiz = {
            'id': quiz_id,
            'title': 'Knowledge check',
            'objectives': '',
            'lesson_id': lesson_id,
            'xp_value': 0,
            'duration_minutes': 10,
        }
        get_client.return_value = client
        course_for_lesson.return_value = (course_id, None)
        authenticated_user.return_value = (client, profile)
        insert.return_value = quiz

        response = self.client.post(
            f'/api/lessons/{lesson_id}/quizzes/',
            data={
                'title': 'Knowledge check',
                'objectives': '',
            },
            content_type='application/json',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 201)
        self.assertEqual(response.json(), {'quiz': quiz})
        require_course_staff.assert_called_once_with(client, profile, course_id)
        insert.assert_called_once_with(
            client,
            'quizzes',
            {
                'title': 'Knowledge check',
                'objectives': '',
                'lesson_id': lesson_id,
                'xp_value': 0,
                'duration_minutes': 10,
            },
            'id,title,objectives,lesson_id,xp_value,duration_minutes,created_at,updated_at',
        )

    @patch('lms_api.workflow_views._require_enrollment')
    @patch('lms_api.workflow_views._course_for_quiz')
    @patch('lms_api.workflow_views._authenticated_user')
    def test_quiz_attempt_does_not_accept_client_selected_pass_mark(
        self,
        authenticated_user,
        course_for_quiz,
        require_enrollment,
    ):
        user_id, quiz_id, question_id = str(uuid4()), str(uuid4()), str(uuid4())
        attempt = {'id': str(uuid4()), 'score': 1, 'total_qns': 2, 'is_passed': True}
        client = MagicMock()
        client.rpc.return_value.execute.return_value.data = attempt
        authenticated_user.return_value = (client, {'id': user_id, 'role': 'Student'})
        course_for_quiz.return_value = (str(uuid4()), str(uuid4()))

        response = self.client.post(
            f'/api/quizzes/{quiz_id}/attempts/',
            data={'answers': {question_id: 'A'}, 'pass_percent': 0},
            content_type='application/json',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 400)
        client.rpc.assert_not_called()
        require_enrollment.assert_called_once()

    @patch('lms_api.workflow_views._require_course_learner_or_staff')
    @patch('lms_api.workflow_views._course_for_quiz')
    @patch('lms_api.workflow_views._authenticated_user')
    def test_tutor_learner_can_submit_a_quiz_attempt(
        self,
        authenticated_user,
        course_for_quiz,
        learner_or_staff,
    ):
        user_id, quiz_id, question_id, session_id = (
            str(uuid4()),
            str(uuid4()),
            str(uuid4()),
            str(uuid4()),
        )
        attempt = {'id': str(uuid4()), 'score': 1, 'total_qns': 1, 'is_passed': True}
        client = MagicMock()
        client.rpc.return_value.execute.return_value.data = attempt
        authenticated_user.return_value = (client, {'id': user_id, 'role': 'Tutor'})
        course_for_quiz.return_value = (str(uuid4()), str(uuid4()))
        learner_or_staff.return_value = True

        response = self.client.post(
            f'/api/quizzes/{quiz_id}/attempts/',
            data={
                'answers': {question_id: 'A'},
                'attempt_session_id': session_id,
            },
            content_type='application/json',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 201)
        self.assertEqual(response.json()['attempt'], attempt)
        client.rpc.assert_called_once_with(
            'submit_lms_quiz_attempt',
            {
                'p_quiz_id': quiz_id,
                'p_answers': {question_id: 'A'},
                'p_attempt_session_id': session_id,
            },
        )

    @patch('lms_api.workflow_views._require_course_learner')
    @patch('lms_api.workflow_views._require_course_learner_or_staff')
    @patch('lms_api.workflow_views._course_for_quiz')
    @patch('lms_api.workflow_views._authenticated_user')
    def test_admin_learner_can_submit_a_quiz_attempt(
        self,
        authenticated_user,
        course_for_quiz,
        learner_or_staff,
        require_course_learner,
    ):
        user_id, quiz_id, question_id, session_id = (
            str(uuid4()),
            str(uuid4()),
            str(uuid4()),
            str(uuid4()),
        )
        course_id = str(uuid4())
        attempt = {'id': str(uuid4()), 'score': 1, 'total_qns': 1, 'is_passed': True}
        client = MagicMock()
        client.rpc.return_value.execute.return_value.data = attempt
        authenticated_user.return_value = (client, {'id': user_id, 'role': 'Admin'})
        course_for_quiz.return_value = (course_id, str(uuid4()))
        learner_or_staff.return_value = False

        response = self.client.post(
            f'/api/quizzes/{quiz_id}/attempts/',
            data={
                'answers': {question_id: 'A'},
                'attempt_session_id': session_id,
            },
            content_type='application/json',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 201)
        require_course_learner.assert_called_once_with(
            client,
            {'id': user_id, 'role': 'Admin'},
            course_id,
        )
        client.rpc.assert_called_once_with(
            'submit_lms_quiz_attempt',
            {
                'p_quiz_id': quiz_id,
                'p_answers': {question_id: 'A'},
                'p_attempt_session_id': session_id,
            },
        )

    @patch('lms_api.workflow_views._authenticated_user')
    def test_quiz_attempt_start_uses_database_timer_session(self, authenticated_user):
        quiz_id = str(uuid4())
        attempt_session = {
            'id': str(uuid4()),
            'started_at': '2026-12-12T10:00:00+00:00',
            'duration_minutes': 15,
        }
        client = MagicMock()
        client.rpc.return_value.execute.return_value.data = attempt_session
        authenticated_user.return_value = (client, {'id': str(uuid4()), 'role': 'Student'})

        response = self.client.post(
            f'/api/quizzes/{quiz_id}/attempts/start/',
            content_type='application/json',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 201)
        self.assertEqual(response.json(), {'attempt_session': attempt_session})
        client.rpc.assert_called_once_with(
            'start_lms_quiz_attempt',
            {'p_quiz_id': quiz_id},
        )

    @patch('lms_api.workflow_views._upload_to_storage')
    @patch('lms_api.workflow_views._insert')
    @patch('lms_api.workflow_views._course_for_module')
    @patch('lms_api.workflow_views._get_one')
    @patch('lms_api.workflow_views._require_course_learner_or_staff')
    @patch('lms_api.workflow_views._authenticated_user')
    def test_enrolled_student_can_upload_assignment_file(
        self,
        authenticated_user,
        learner_or_staff,
        get_one,
        course_for_module,
        insert,
        upload_to_storage,
    ):
        user_id, assignment_id, module_id = str(uuid4()), str(uuid4()), str(uuid4())
        submission = {
            'id': str(uuid4()),
            'user_id': user_id,
            'module_id': module_id,
            'assignment_id': assignment_id,
            'upload_url': f'{user_id}/{assignment_id}/{"a" * 32}.pdf',
        }
        client = MagicMock()
        authenticated_user.return_value = (client, {'id': user_id, 'role': 'Student'})
        get_one.return_value = {'id': assignment_id, 'module_id': module_id}
        course_for_module.return_value = str(uuid4())
        learner_or_staff.return_value = True
        insert.return_value = submission

        response = self.client.post(
            f'/api/assignments/{assignment_id}/submissions/',
            {'file': SimpleUploadedFile('work.pdf', b'pdf-content', content_type='application/pdf')},
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 201)
        self.assertEqual(response.json()['submission'], submission)
        upload_to_storage.assert_called_once()
        insert.assert_called_once()

    @patch.dict('os.environ', {
        'SUPABASE_URL': 'https://project.supabase.co',
    })
    @patch('lms_api.workflow_views._insert')
    @patch('lms_api.workflow_views._course_for_module')
    @patch('lms_api.workflow_views._get_one')
    @patch('lms_api.workflow_views._require_course_learner_or_staff')
    @patch('lms_api.workflow_views._authenticated_user')
    def test_assignment_submission_rejects_untrusted_https_url(
        self,
        authenticated_user,
        learner_or_staff,
        get_one,
        course_for_module,
        insert,
    ):
        user_id, assignment_id, module_id = str(uuid4()), str(uuid4()), str(uuid4())
        client = MagicMock()
        authenticated_user.return_value = (client, {'id': user_id, 'role': 'Student'})
        get_one.return_value = {'id': assignment_id, 'module_id': module_id}
        course_for_module.return_value = str(uuid4())
        learner_or_staff.return_value = True

        response = self.client.post(
            f'/api/assignments/{assignment_id}/submissions/',
            data={'upload_url': 'https://untrusted.example/work.pdf'},
            content_type='application/json',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 400)
        insert.assert_not_called()

    @patch('lms_api.workflow_views._authenticated_client')
    def test_tutor_learner_lesson_completion_uses_database_workflow(
        self,
        authenticated_client,
    ):
        lesson_id = str(uuid4())
        client = MagicMock()
        client.rpc.return_value.execute.return_value.data = {
            'id': str(uuid4()),
            'lesson_id': lesson_id,
            'completed_at': '2026-11-25T10:00:00+00:00',
        }
        authenticated_client.return_value = client

        response = self.client.post(
            f'/api/lessons/{lesson_id}/complete/',
            data={},
            content_type='application/json',
            HTTP_AUTHORIZATION='Bearer test-token',
        )

        self.assertEqual(response.status_code, 200)
        client.rpc.assert_called_once_with('complete_lms_lesson', {'p_lesson_id': lesson_id})
