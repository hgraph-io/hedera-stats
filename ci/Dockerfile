# Test database for ci/test-migrations.sh: production's Postgres version plus the two
# extensions the migrations expect a superuser to have installed. Never deployed.

FROM docker.io/library/postgres:16.6-bookworm AS timestamp9
# Only the headers are needed from postgresql-server-dev, so unpack it instead of installing
# it, which would download all of LLVM.
RUN apt-get update \
    && apt-get install -y --no-install-recommends cmake g++ make libkrb5-dev \
    && cd /tmp && apt-get download postgresql-server-dev-16 \
    && dpkg -x postgresql-server-dev-16_*.deb /
# timestamp9 1.4.0, the version production runs. It has no Debian package.
ADD https://github.com/optiver/timestamp9.git#4264398fab01b94e36eb58f53cd89ede4ead6d63 /timestamp9
RUN cmake -S /timestamp9 -B /timestamp9/build && make -C /timestamp9/build install DESTDIR=/out

FROM docker.io/library/postgres:16.6-bookworm
RUN apt-get update \
    && apt-get install -y --no-install-recommends postgresql-16-http \
    && rm -rf /var/lib/apt/lists/*
COPY --from=timestamp9 /out/ /
COPY setup.sql /docker-entrypoint-initdb.d/
