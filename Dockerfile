# Salon Finder web app: builds the Flutter web release and serves it with Nginx.
#
#   docker build -t salon-web --build-arg API_URL=https://api.yourdomain.com .
#   docker run -p 8080:80 salon-web

# Stage 1: build the Flutter web app
# Installs the same Flutter version used locally (3.47.6 = Dart 3.13.5, which
# pubspec.yaml requires). The prebuilt cirruslabs/flutter images stop at
# 3.44 (Dart 3.12), which fails `flutter pub get`.
FROM debian:bookworm-slim AS build

ARG FLUTTER_VERSION=3.47.6
RUN apt-get update \
  && apt-get install -y --no-install-recommends git curl unzip xz-utils ca-certificates \
  && rm -rf /var/lib/apt/lists/*

RUN git clone --depth 1 --branch ${FLUTTER_VERSION} \
      https://github.com/flutter/flutter.git /opt/flutter
ENV PATH="/opt/flutter/bin:/opt/flutter/bin/cache/dart-sdk/bin:${PATH}"
RUN flutter config --no-analytics --enable-web && flutter precache --web

WORKDIR /app

# Fetch packages first so this layer is cached until pubspec changes.
COPY pubspec.yaml pubspec.lock ./
RUN flutter pub get

COPY . .

# The API address is compiled into the web app (see lib/core/api_client.dart).
# The browser calls it directly, so it must be reachable from the user's
# machine, not a Docker-internal name like http://backend:4000.
ARG API_URL=http://localhost:4000
RUN flutter build web --release --dart-define=API_URL=${API_URL}

# Stage 2: serve the built files with Nginx
FROM nginx:alpine

COPY --from=build /app/build/web /usr/share/nginx/html

EXPOSE 80
CMD ["nginx", "-g", "daemon off;"]
