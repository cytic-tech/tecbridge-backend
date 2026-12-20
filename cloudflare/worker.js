import { DurableObject } from 'cloudflare:workers';

const PORT = 8000;
const INACTIVITY_TIMEOUT_MS = 10 * 60 * 1000;
const REQUIRED_SECRETS = [
  'DJANGO_SECRET_KEY',
  'SUPABASE_URL',
  'SUPABASE_ANON_KEY',
];
const CONTAINER_ENV_NAMES = [
  ...REQUIRED_SECRETS,
  'DJANGO_DEBUG',
  'DJANGO_ALLOWED_HOSTS',
  'DJANGO_USE_X_FORWARDED_HOST',
  'CORS_ALLOWED_ORIGINS',
  'CSRF_TRUSTED_ORIGINS',
  'SUPABASE_POSTGREST_TIMEOUT',
  'SUPABASE_STORAGE_TIMEOUT',
  'SUPABASE_FUNCTION_TIMEOUT',
  'DJANGO_DATA_UPLOAD_MAX_MEMORY_SIZE',
  'DJANGO_FILE_UPLOAD_MAX_MEMORY_SIZE',
];

export class DjangoContainer extends DurableObject {
  starting;
  ready = false;

  async fetch(request) {
    await this.startAndWaitForPort();

    const publicUrl = new URL(request.url);
    const publicHost = publicUrl.host;
    const publicProtocol = publicUrl.protocol.slice(0, -1);
    publicUrl.protocol = 'http:';
    publicUrl.host = 'container';

    const forwarded = new Request(publicUrl, request);
    forwarded.headers.delete('host');
    forwarded.headers.set('X-Forwarded-Host', publicHost);
    forwarded.headers.set('X-Forwarded-Proto', publicProtocol);

    return this.ctx.container.getTcpPort(PORT).fetch(forwarded);
  }

  async startAndWaitForPort() {
    if (this.ctx.container.running && this.ready) {
      return;
    }

    this.ready = false;
    this.starting ??= this.startAndCheckHealth().finally(() => {
      this.starting = undefined;
    });
    await this.starting;
    this.ready = true;
  }

  async startAndCheckHealth() {
    const container = this.ctx.container;
    const missingSecrets = REQUIRED_SECRETS.filter(
      (name) => typeof this.env[name] !== 'string' || !this.env[name].trim(),
    );
    if (missingSecrets.length) {
      throw new Error(`Missing required Worker secrets: ${missingSecrets.join(', ')}`);
    }

    await container.setInactivityTimeout(INACTIVITY_TIMEOUT_MS);
    if (!container.running) {
      const env = Object.fromEntries(
        CONTAINER_ENV_NAMES
          .filter((name) => typeof this.env[name] === 'string')
          .map((name) => [name, this.env[name]]),
      );
      container.start({
        image: container.images.base,
        instance: 'basic',
        enableInternet: true,
        env,
      });
    }

    const port = container.getTcpPort(PORT);
    let lastError;
    for (let attempt = 0; attempt < 100; attempt += 1) {
      try {
        const response = await port.fetch('http://container/api/health/', {
          signal: AbortSignal.timeout(1000),
        });
        const ready = response.ok;
        await response.body?.cancel();
        if (ready) {
          return;
        }
        lastError = new Error(`Django health check returned ${response.status}`);
      } catch (error) {
        lastError = error;
      }
      await scheduler.wait(200);
    }

    throw new Error('Django container did not become ready on port 8000.', {
      cause: lastError,
    });
  }
}

export default {
  async fetch(request, env) {
    return env.DJANGO_CONTAINER.getByName('tecbridge-api').fetch(request);
  },
};
