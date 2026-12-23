FROM rocker/r-ver:4.6.2@sha256:110cf95959f349835d9885b80772332a2bae4512c19afce99828d4a194ebe84c
WORKDIR /app
RUN apt-get update && apt-get install -y --no-install-recommends \
    libxml2-dev libicu-dev pkg-config \
    && rm -rf /var/lib/apt/lists/*
COPY packages.lock install.R ./
ENV MAKEFLAGS=-j3 TZ=UTC
RUN Rscript --vanilla install.R runtime
COPY Makefile guard.c triage.R ./
COPY R ./R
RUN make guard.so
# Drop build headers and the unused service manager from the runtime.
RUN apt-get update && apt-get upgrade -y \
    && apt-get purge -y linux-libc-dev \
    && rm -rf /var/lib/apt/lists/* /usr/bin/pebble
USER 65532:65532
ENTRYPOINT ["Rscript", "--vanilla", "triage.R"]
