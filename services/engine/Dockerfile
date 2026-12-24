FROM python:3.12-slim
ENV PYTHONUNBUFFERED=1 PIP_NO_CACHE_DIR=1 PIP_DISABLE_PIP_VERSION_CHECK=1
WORKDIR /app
COPY requirements.lock ./
# Only what the lock names, each file checked against its hash.
RUN pip install --require-hashes -r requirements.lock
# The package runs from where it is: installing it would fetch a build tool that
# the lock doesn't name.
ENV PYTHONPATH=/app
COPY mila_engine ./mila_engine
RUN useradd --system engine
USER engine
# PORT may be set by the host.
CMD ["sh", "-c", "exec uvicorn mila_engine.api:create_app --factory --host 0.0.0.0 --port ${PORT:-8100}"]
