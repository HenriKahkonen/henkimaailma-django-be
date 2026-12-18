FROM python:3.12-slim

WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY . .

RUN python manage.py collectstatic --noinput

CMD ["gunicorn", "henkimaailma_be.wsgi:application", "--bind", "0.0.0.0:8000", "--workers", "2", "--log-level", "info", "--capture-output"]