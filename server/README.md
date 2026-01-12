# Sleep App Backend (Express + Supabase)

Minimal backend for WhatsApp-style invites and friend sleep status.

## APIs
- `POST /invites` → { code, inviteUrl }
- `POST /invites/accept` → { code, inviteeId }
- `GET /friends?userId=...` → { friends: [] }
- `GET /friends/:id` → { userId, status }
- `POST /status` → { userId, isAsleep }

## Supabase Schema (SQL)
```sql
create table if not exists users (
  id text primary key,
  name text,
  avatar text,
  created_at timestamptz default now()
);

create table if not exists invites (
  id bigserial primary key,
  code text unique not null,
  inviter_id text not null references users(id),
  invitee_id text references users(id),
  status text not null default 'pending',
  expires_at timestamptz
);

create table if not exists friendships (
  id bigserial primary key,
  user_id text not null references users(id),
  friend_id text not null references users(id),
  created_at timestamptz default now()
);

create table if not exists sleep_status (
  id bigserial primary key,
  user_id text not null references users(id),
  is_asleep boolean not null,
  updated_at timestamptz default now()
);

create view friendships_view as
select f.user_id, u.id as friend_id, u.name, u.avatar,
  (select s.is_asleep from sleep_status s where s.user_id = u.id order by s.updated_at desc limit 1) as is_asleep,
  (select s.updated_at from sleep_status s where s.user_id = u.id order by s.updated_at desc limit 1) as last_updated
from friendships f
join users u on u.id = f.friend_id;
```

## Local Dev
```bash
# In server folder
cp .env.example .env
# set SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY, PUBLIC_BASE_URL
npm i
npm run dev
```

## Deploy (Railway)
```bash
# Install Railway CLI
npm i -g @railway/cli
railway init
railway up
# set variables: SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY, PUBLIC_BASE_URL
```

## Custom Domain
- Buy domain (e.g. on Cloudflare Registrar).
- Point DNS A/CNAME to Railway service.
- Set `PUBLIC_BASE_URL=https://yourdomain.com`.

