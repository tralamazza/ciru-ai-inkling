
FROM docker.io/library/ubuntu:24.04

ENV DEBIAN_FRONTEND=noninteractive
ENV PATH="/opt/venv/bin:/root/.local/bin:${PATH}"
ENV UV_NO_CACHE=1
ENV UV_LINK_MODE=copy

# System dependencies, including Triton compilation headers
RUN apt-get update && apt-get install -y \
    git \
    curl \
    ca-certificates \
    build-essential \
    python3.12 \
    python3.12-venv \
    python3.12-dev \
    libnuma1 \
    && rm -rf /var/lib/apt/lists/*

# Install uv
RUN curl -LsSf https://astral.sh/uv/install.sh | sh

# Python environment
RUN uv venv --python 3.12 /opt/venv

# ROCm and vLLM runtime
RUN uv pip install --python /opt/venv/bin/python \
    --extra-index-url https://wheels.vllm.ai/rocm/0.34.0/rocm100/ \
    'vllm==0.34.0+rocm100' \
    'huggingface-hub==2.4.0' \
    'safetensors==0.8.0'

# Separate Transformers dependencies
RUN uv pip install --python /opt/venv/bin/python \
    --target /opt/transformers-deps \
    --no-deps \
    'huggingface-hub==1.31.0' \
    'safetensors==0.8.0'

# CIRU v1.7.0
RUN git clone --depth 1 --branch v1.7.0 \
    https://github.com/ciru-ai/Inkling-2-Mini-CIRU-Halo-Agent-gfx1151.git \
    /opt/ciru-src

WORKDIR /opt/ciru-src

RUN bash scripts/install.sh \
    --venv /opt/venv \
    --transformers-deps /opt/transformers-deps \
    --prefix /opt/ciru

# Attribution for the ROCm SDK wheels, which ship no license text.
COPY notices/ /opt/ciru/notices/

# Provenance: lets GitHub link the published package to this repository on push.
LABEL org.opencontainers.image.source="https://github.com/tralamazza/ciru-ai-inkling"

EXPOSE 18753

ENTRYPOINT ["/opt/ciru/serve.sh"]

CMD ["--model", "/models/inkling", \
     "--host", "0.0.0.0", \
     "--context", "524288", \
     "--kv-mib", "32768", \
     "--tools"]

