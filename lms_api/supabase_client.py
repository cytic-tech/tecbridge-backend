import os

from django.conf import settings
from supabase import Client, ClientOptions, create_client

from .performance import _MonitoredSupabaseClient


class SupabaseConfigurationError(Exception):
    pass


def get_supabase_client(
    access_token: str | None = None,
) -> Client | _MonitoredSupabaseClient:
    url = os.environ.get('SUPABASE_URL')
    key = os.environ.get('SUPABASE_ANON_KEY')
    if not url or not key:
        raise SupabaseConfigurationError(
            'SUPABASE_URL and SUPABASE_ANON_KEY must be configured.'
        )

    options = ClientOptions()
    if access_token:
        options.headers['Authorization'] = f'Bearer {access_token}'
    client = create_client(url, key, options=options)
    if access_token:
        client.postgrest.auth(access_token)
    return _MonitoredSupabaseClient(client) if settings.DEBUG else client
