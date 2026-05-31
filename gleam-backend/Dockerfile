FROM erlang:26-alpine AS builder

RUN apk add --no-cache cargo rustup
RUN rustup-init -y && source "$HOME/.cargo/env" && cargo install gleam

WORKDIR /app
COPY . .

RUN source "$HOME/.cargo/env" && gleam build

FROM erlang:26-alpine

WORKDIR /app
COPY --from=builder /app/build /app/build
COPY --from=builder /app/config /app/config

EXPOSE 8080

CMD ["erl", "-noshell", "-eval", "application:ensure_all_started(tm18)"]
