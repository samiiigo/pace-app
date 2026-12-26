FROM rust:bookworm AS build
WORKDIR /app
COPY Cargo.toml Cargo.lock openapi.json ./
COPY src ./src
RUN cargo build --release --locked

FROM debian:bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends curl \
    && rm -rf /var/lib/apt/lists/* \
    && useradd --create-home --uid 10001 pace
WORKDIR /app
COPY --from=build /app/target/release/pace-api /usr/local/bin/pace-api
COPY migrations/*.sql ./migrations/
ENV PACE_BIND=0.0.0.0:8000
USER pace
EXPOSE 8000
CMD ["pace-api"]
