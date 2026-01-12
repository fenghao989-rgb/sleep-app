# Dart Shelf Backend (Invite + Friends + Sleep Status)

## Run locally
```bash
cd server_dart
flutter pub get
/Users/fengyaming/development/flutter/bin/cache/dart-sdk/bin/dart run bin/server.dart
# Server listens on :3000
```

## Docker build & run
```bash
cd server_dart
docker build -t sleep-backend-dart .
docker run -p 3000:3000 -e PORT=3000 sleep-backend-dart
```

## Railway deploy (container)
1) Install Railway CLI: `npm i -g @railway/cli`
2) In `server_dart/`:
```bash
railway init    # create project
railway up      # builds Dockerfile and deploys
```
3) Set env vars in Railway dashboard (or `railway variables`):
- `PUBLIC_BASE_URL` (e.g. https://yourdomain.com)
- `PORT=3000`

## Render deploy (recommended if Railway limited plan)
1) 确保代码在 Git 仓库（根目录包含 render.yaml）并推到 GitHub。
2) 登录 https://render.com → New Web Service → 选该仓库。
	- Environment: Docker
	- Dockerfile path: `./server_dart/Dockerfile`
	- Root directory: `.`
	- Health check path: `/health`
3) Environment Variables:
	- `PORT=3000`
	- `PUBLIC_BASE_URL=https://<Render子域或自定义域>`
4) 部署完成后，用 Render 提供的子域访问 `/health` 验证。
5) Flutter 运行时指定：`--dart-define=API_BASE_URL=https://<Render子域>`

## API quick test
```bash
curl -s http://127.0.0.1:3000/health
curl -s -X POST http://127.0.0.1:3000/invites -H "Content-Type: application/json" -d '{"inviterId":"demo-user-1"}'
curl -s http://127.0.0.1:3000/friends?userId=demo-user-1
curl -s -X POST http://127.0.0.1:3000/status -H "Content-Type: application/json" -d '{"userId":"demo-user-2","isAsleep":true}'
```

## Notes
- In-memory storage by default; set `PUBLIC_BASE_URL` for generated invite links.
- If later using Supabase/Postgres, mirror the same routes.
