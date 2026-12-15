import os
import hashlib
import threading
import time
from collections import OrderedDict

from django.conf import settings
from supabase import Client, ClientOptions, create_client

from .performance import _MonitoredSupabaseClient


class SupabaseConfigurationError(Exception):
    pass


_CLIENT_CACHE_MAX_SIZE = 128
_CLIENT_CACHE_TTL_SECONDS = 300
_client_cache: OrderedDict[str, tuple[float, Client]] = OrderedDict()
_client_cache_lock = threading.Lock()


def _client_cache_key(access_token: str | None) -> str:
    value = access_token or 'anon'
    return hashlib.sha256(value.encode('utf-8')).hexdigest()


def _get_or_create_client(access_token: str | None) -> Client:
    now = time.monotonic()
    cache_key = _client_cache_key(access_token)

    with _client_cache_lock:
        cached = _client_cache.get(cache_key)
        if cached is not None:
            expires_at, client = cached
            if expires_at > now:
                _client_cache.move_to_end(cache_key)
                return client
            del _client_cache[cache_key]

        url = os.environ.get('SUPABASE_URL')
        key = os.environ.get('SUPABASE_ANON_KEY')
        if not url or not key:
            raise SupabaseConfigurationError(
                'SUPABASE_URL and SUPABASE_ANON_KEY must be configured.'
            )

        timeout = float(os.environ.get('SUPABASE_POSTGREST_TIMEOUT', '15'))
        options = ClientOptions(
            postgrest_client_timeout=timeout,
            postgrest_client_retry=True,
            storage_client_timeout=int(
                os.environ.get('SUPABASE_STORAGE_TIMEOUT', '20')
            ),
            function_client_timeout=int(
                os.environ.get('SUPABASE_FUNCTION_TIMEOUT', '5')
            ),
        )
        if access_token:
            options.headers['Authorization'] = f'Bearer {access_token}'
        client = create_client(url, key, options=options)
        if access_token:
            client.postgrest.auth(access_token)

        _client_cache[cache_key] = (now + _CLIENT_CACHE_TTL_SECONDS, client)
        while len(_client_cache) > _CLIENT_CACHE_MAX_SIZE:
            _client_cache.popitem(last=False)
        return client


def get_supabase_client(
    access_token: str | None = None,
) -> Client | _MonitoredSupabaseClient:
    client = _get_or_create_client(access_token)
    return _MonitoredSupabaseClient(client) if settings.DEBUG else client
