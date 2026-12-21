FROM python:3.12-slim
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1
WORKDIR /app
COPY pyproject.toml ./
COPY pace_api ./pace_api
COPY alembic.ini ./
COPY migrations ./migrations
RUN pip install --no-cache-dir ".[sync]" && useradd --create-home pace
USER pace
EXPOSE 8000
CMD ["uvicorn", "pace_api.main:create_app", "--factory", "--host", "0.0.0.0", "--port", "8000"]
