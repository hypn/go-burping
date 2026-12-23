# Reproducible, isolated build env for find.sh. Optional -- find.sh also runs on the host
# if git, gcc, curl and tar are present.
#
#   docker build -t go-burp-build signature-finder
#   docker run --rm \
#     -v "$PWD/test-app:/test-app:ro" \
#     -v "$PWD/signature-finder/out:/out" \
#     go-burp-build 1.28.0 /test-app /out
#
FROM debian:stable-slim
RUN apt-get update && apt-get install -y --no-install-recommends \
      git gcc libc6-dev curl ca-certificates binutils python3 \
    && rm -rf /var/lib/apt/lists/*
COPY find.sh gen_signature.py /usr/local/bin/
RUN chmod +x /usr/local/bin/find.sh
WORKDIR /work
ENTRYPOINT ["/usr/local/bin/find.sh"]
