# Adds Gitleaks to the application image. Build through evaluation/run.sh.
FROM secret-triage:demo
USER root
RUN set -eu; \
    apt-get update; apt-get install -y --no-install-recommends curl ca-certificates; \
    rm -rf /var/lib/apt/lists/*; \
    case "$(uname -m)" in \
      x86_64) arch=x64; sum=551f6fc83ea457d62a0d98237cbad105af8d557003051f41f3e7ca7b3f2470eb ;; \
      aarch64) arch=arm64; sum=e4a487ee7ccd7d3a7f7ec08657610aa3606637dab924210b3aee62570fb4b080 ;; \
      *) exit 2 ;; \
    esac; \
    curl -fsSL -o /tmp/tool.tgz "https://github.com/gitleaks/gitleaks/releases/download/v8.30.1/gitleaks_8.30.1_linux_$arch.tar.gz"; \
    echo "$sum  /tmp/tool.tgz" | sha256sum -c -; \
    tar -xzf /tmp/tool.tgz -C /usr/local/bin gitleaks; \
    rm /tmp/tool.tgz
COPY fetch.py extract.R report.R train.R tuning.csv heldout.csv /app/evaluation/
USER 65532:65532
ENTRYPOINT ["bash", "-c"]
