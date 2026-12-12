import logging
from collections.abc import Callable
from contextvars import ContextVar
from time import perf_counter
from typing import Any

from django.conf import settings
from django.db import connection
from django.http import HttpRequest, HttpResponseBase


logger = logging.getLogger(__name__)
_request_queries: ContextVar[list[tuple[str, float]] | None] = ContextVar(
    'lms_api_request_queries',
    default=None,
)
_supabase_auth_ms: ContextVar[float | None] = ContextVar(
    'lms_api_supabase_auth_ms',
    default=None,
)


def _record_postgrest_query(target: str, elapsed_ms: float) -> None:
    queries = _request_queries.get()
    if queries is not None:
        queries.append((target, elapsed_ms))


def record_supabase_auth_time(elapsed_ms: float) -> None:
    current = _supabase_auth_ms.get()
    if current is not None:
        _supabase_auth_ms.set(current + elapsed_ms)


class _MonitoredPostgrestQuery:
    def __init__(self, query: Any, target: str, operation: str = 'select'):
        self._query = query
        self._target = target
        self._operation = operation

    def __getattr__(self, name: str) -> Any:
        attribute = getattr(self._query, name)
        if not callable(attribute):
            return attribute

        def call(*args: Any, **kwargs: Any) -> Any:
            if name == 'execute':
                started = perf_counter()
                try:
                    return attribute(*args, **kwargs)
                finally:
                    _record_postgrest_query(
                        f'{self._target}.{self._operation}',
                        (perf_counter() - started) * 1000,
                    )

            operation = (
                name
                if name in {'insert', 'upsert', 'update', 'delete'}
                else self._operation
            )
            result = attribute(*args, **kwargs)
            if result is self._query:
                self._operation = operation
                return self
            if callable(getattr(result, 'execute', None)):
                return _MonitoredPostgrestQuery(result, self._target, operation)
            return result

        return call


class _MonitoredSupabaseClient:
    def __init__(self, client: Any):
        self._client = client

    def table(self, name: str, *args: Any, **kwargs: Any) -> _MonitoredPostgrestQuery:
        return _MonitoredPostgrestQuery(
            self._client.table(name, *args, **kwargs),
            name,
        )

    def rpc(self, function: str, *args: Any, **kwargs: Any) -> _MonitoredPostgrestQuery:
        return _MonitoredPostgrestQuery(
            self._client.rpc(function, *args, **kwargs),
            f'rpc:{function}',
            'call',
        )

    def __getattr__(self, name: str) -> Any:
        return getattr(self._client, name)


class ApiPerformanceMiddleware:
    def __init__(
        self,
        get_response: Callable[[HttpRequest], HttpResponseBase],
    ) -> None:
        self.get_response = get_response

    def __call__(self, request: HttpRequest) -> HttpResponseBase:
        if not settings.DEBUG or not request.path.startswith('/api/'):
            return self.get_response(request)

        queries: list[tuple[str, float]] = []
        token = _request_queries.set(queries)
        auth_token = _supabase_auth_ms.set(0.0)
        started = perf_counter()
        django_sql_start = len(connection.queries)
        try:
            response = self.get_response(request)
        except Exception:
            django_sql_count, django_sql_ms = self._django_sql_summary(django_sql_start)
            supabase_auth_ms = _supabase_auth_ms.get() or 0.0
            self._log_request(
                request,
                500,
                started,
                queries,
                django_sql_count,
                django_sql_ms,
                supabase_auth_ms,
            )
            raise
        else:
            django_sql_count, django_sql_ms = self._django_sql_summary(django_sql_start)
            supabase_auth_ms = _supabase_auth_ms.get() or 0.0
            elapsed_ms, postgrest_ms, other_ms = self._log_request(
                request,
                response.status_code,
                started,
                queries,
                django_sql_count,
                django_sql_ms,
                supabase_auth_ms,
            )
            response['X-Debug-Request-Ms'] = f'{elapsed_ms:.1f}'
            response['X-Debug-Django-SQL-Count'] = str(django_sql_count)
            response['X-Debug-Django-SQL-Ms'] = f'{django_sql_ms:.1f}'
            response['X-Debug-Supabase-Auth-Ms'] = f'{supabase_auth_ms:.1f}'
            response['X-Debug-PostgREST-Count'] = str(len(queries))
            response['X-Debug-PostgREST-Ms'] = f'{postgrest_ms:.1f}'
            response['X-Debug-Other-Ms'] = f'{other_ms:.1f}'
            return response
        finally:
            _request_queries.reset(token)
            _supabase_auth_ms.reset(auth_token)

    @staticmethod
    def _log_request(
        request: HttpRequest,
        status_code: int,
        started: float,
        queries: list[tuple[str, float]],
        django_sql_count: int,
        django_sql_ms: float,
        supabase_auth_ms: float,
    ) -> tuple[float, float, float]:
        route = getattr(request.resolver_match, 'route', None) or 'unresolved'
        postgrest_ms = sum(duration for _, duration in queries)
        elapsed_ms = (perf_counter() - started) * 1000
        other_ms = max(elapsed_ms - postgrest_ms - supabase_auth_ms, 0)
        slowest = max(queries, key=lambda query: query[1], default=None)
        logger.info(
            'API PERF method=%s route=%s status=%s elapsed_ms=%.1f '
            'django_sql_queries=%s django_sql_ms=%.1f '
            'supabase_auth_ms=%.1f '
            'postgrest_requests=%s postgrest_ms=%.1f other_ms=%.1f '
            'slowest_postgrest=%s',
            request.method,
            route,
            status_code,
            elapsed_ms,
            django_sql_count,
            django_sql_ms,
            supabase_auth_ms,
            len(queries),
            postgrest_ms,
            other_ms,
            f'{slowest[0]}:{slowest[1]:.1f}ms' if slowest else 'none',
        )
        return elapsed_ms, postgrest_ms, other_ms

    @staticmethod
    def _django_sql_summary(start_index: int) -> tuple[int, float]:
        queries = connection.queries[start_index:]
        return (
            len(queries),
            sum(float(query['time']) * 1000 for query in queries),
        )
