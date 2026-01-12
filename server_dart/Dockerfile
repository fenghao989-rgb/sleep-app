# Multi-stage build for Dart shelf API
FROM dart:stable AS build
WORKDIR /app
COPY pubspec.* ./
RUN dart pub get
COPY . .
RUN dart pub get --offline
RUN dart compile exe bin/server.dart -o /app/bin/server

FROM dart:stable AS run
WORKDIR /app
COPY --from=build /app/bin/server /app/server
ENV PORT=3000
EXPOSE 3000
CMD ["/app/server"]
