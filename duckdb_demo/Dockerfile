FROM ghcr.io/astral-sh/uv:0.13.17-python3.13-trixie-slim

ARG HOST_UID=1000
ARG HOST_GID=1000

# Matching the host user keeps files written to the bind mount owned by you.
RUN groupadd --non-unique --gid ${HOST_GID} app \
    && useradd --non-unique --uid ${HOST_UID} --gid ${HOST_GID} --create-home app \
    && mkdir -p /app /opt/venv \
    && chown app:app /app /opt/venv

# The virtualenv lives outside /app so the bind mount can't hide it.
ENV UV_PROJECT_ENVIRONMENT=/opt/venv \
    UV_LINK_MODE=copy \
    UV_PYTHON_DOWNLOADS=never \
    UV_NO_CACHE=1 \
    PATH=/opt/venv/bin:$PATH \
    PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1

USER app
WORKDIR /app

COPY --chown=app:app pyproject.toml uv.lock ./
RUN uv sync --locked

# Extensions are separate signed binaries, normally downloaded on first use.
# Installing them here means the examples never download anything.
RUN for ext in httpfs postgres sqlite ducklake iceberg delta avro fts vss spatial quack; do \
      duckdb -bail -c "INSTALL ${ext};" || exit 1; \
    done

CMD ["duckdb"]
