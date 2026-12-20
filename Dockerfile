FROM --platform=linux/amd64 python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    DJANGO_SETTINGS_MODULE=tecbridge_api.settings

WORKDIR /app

COPY requirements.txt requirements-cloudflare.txt ./
RUN pip install --no-cache-dir -r requirements-cloudflare.txt

COPY . .

RUN DJANGO_SECRET_KEY=build-only-not-a-real-secret python manage.py collectstatic --noinput

EXPOSE 8000

CMD ["gunicorn", "tecbridge_api.wsgi:application", "--bind", "0.0.0.0:8000", "--workers", "2", "--timeout", "60", "--access-logfile", "-", "--error-logfile", "-"]
