from types import SimpleNamespace
from unittest import TestCase
from unittest.mock import patch

from django.http import HttpResponse
from django.test import RequestFactory, override_settings

from .performance import (
    ApiPerformanceMiddleware,
    _MonitoredSupabaseClient,
    _request_queries,
    record_supabase_auth_time,
)


class FakePostgrestQuery:
    def select(self, fields):
        return self

    def insert(self, payload):
        return self

    def execute(self):
        return SimpleNamespace(data=[])


class FakeSupabaseClient:
    def table(self, name):
        return FakePostgrestQuery()

    def rpc(self, function, *args, **kwargs):
        return FakePostgrestQuery()


class PostgrestMonitoringTests(TestCase):
    def test_records_postgrest_execution_count_and_target(self):
        queries = []
        token = _request_queries.set(queries)
        try:
            client = _MonitoredSupabaseClient(FakeSupabaseClient())
            client.table('enrollment').select('id').execute()
            client.rpc('get_student_lms_analytics').execute()
            client.table('assignment_upload').insert({'user_id': 'student'}).execute()
        finally:
            _request_queries.reset(token)

        self.assertEqual(
            [target for target, _ in queries],
            [
                'enrollment.select',
                'rpc:get_student_lms_analytics.call',
                'assignment_upload.insert',
            ],
        )
        self.assertTrue(all(duration >= 0 for _, duration in queries))

    @override_settings(DEBUG=True)
    def test_api_middleware_logs_request_and_postgrest_timings(self):
        request = RequestFactory().get('/api/analytics/student/')
        request.resolver_match = SimpleNamespace(route='analytics/student/')

        def get_response(_request):
            record_supabase_auth_time(12.5)
            _MonitoredSupabaseClient(FakeSupabaseClient()).table(
                'enrollment'
            ).select('id').execute()
            return HttpResponse(status=200)

        with patch('lms_api.performance.logger.info') as log_info:
            response = ApiPerformanceMiddleware(get_response)(request)

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response['X-Debug-Django-SQL-Count'], '0')
        self.assertEqual(response['X-Debug-Supabase-Auth-Ms'], '12.5')
        self.assertEqual(response['X-Debug-PostgREST-Count'], '1')
        self.assertIn('X-Debug-Request-Ms', response)
        log_info.assert_called_once()
        self.assertEqual(log_info.call_args.args[8], 1)
        self.assertTrue(log_info.call_args.args[11].startswith('enrollment.select:'))
