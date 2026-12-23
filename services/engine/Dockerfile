FROM python:3.12-slim
ENV PYTHONUNBUFFERED=1 PIP_NO_CACHE_DIR=1 PIP_DISABLE_PIP_VERSION_CHECK=1
WORKDIR /app
COPY requirements.lock ./
RUN pip install -r requirements.lock
COPY pyproject.toml ./
COPY mila_engine ./mila_engine
RUN pip install --no-deps .
RUN useradd --system engine
USER engine
# Render sets PORT. The cron job overrides this command (see render.yaml).
CMD ["sh", "-c", "exec uvicorn mila_engine.api:create_app --factory --host 0.0.0.0 --port ${PORT:-8100}"]
