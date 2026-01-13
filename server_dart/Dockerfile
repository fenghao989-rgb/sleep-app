# Multi-stage build for Dart shelf API
FROM dart:stable AS build
WORKDIR /app
# Copy only package files first to fetch dependencies
COPY server_dart/pubspec.* ./
RUN dart pub get

# Copy only the server sources (avoid copying the whole repo)
COPY server_dart/bin ./bin
COPY server_dart/lib ./lib

RUN dart compile exe bin/server.dart -o /app/bin/server

FROM dart:stable AS run
WORKDIR /app
COPY --from=build /app/bin/server /app/server
ENV PORT=3000
EXPOSE 3000
CMD ["/app/server"]
