#!/usr/bin/env bash
# Local development only: creates (or completes) the first admin account in the local Supabase stack.
# Usage: scripts/dev-create-admin.sh [email first_name last_name]
# Values come from the arguments or from the git-ignored .env (DEV_ADMIN_EMAIL, DEV_ADMIN_FIRST_NAME, DEV_ADMIN_LAST_NAME).
# Password: DEV_ADMIN_PASSWORD (environment or .env) if set, otherwise a random one that is printed once.
# Goes through the same paths as the real flow: GoTrue admin API, then the create_user_profile RPC as service_role.
# It does not depend on the invitation flow. Never point it at a remote project: it only talks to `supabase status`.
set -euo pipefail

cd "$(dirname "$0")/.."
if [ -f .env ]; then set -a; . ./.env; set +a; fi

usage="usage: dev-create-admin.sh [email first_name last_name] (or set DEV_ADMIN_EMAIL, DEV_ADMIN_FIRST_NAME, DEV_ADMIN_LAST_NAME in .env)"
email=${1:-${DEV_ADMIN_EMAIL:-}};            [ -n "$email" ]      || { echo "$usage"; exit 1; }
first_name=${2:-${DEV_ADMIN_FIRST_NAME:-}};  [ -n "$first_name" ] || { echo "$usage"; exit 1; }
last_name=${3:-${DEV_ADMIN_LAST_NAME:-}};    [ -n "$last_name" ]  || { echo "$usage"; exit 1; }
eval "$(supabase status -o env | grep -E '^(API_URL|SECRET_KEY)=')"
case "$API_URL" in http://127.0.0.1:*|http://localhost:*) ;; *) echo "refusing: API_URL is not local ($API_URL)"; exit 1 ;; esac
db() { docker exec supabase_db_daiku-db psql -U postgres -d postgres -At -c "$1"; }

tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT

generated=""
password=${DEV_ADMIN_PASSWORD:-}
if [ -z "$password" ]; then
  password=$(python3 -c 'import secrets; print(secrets.token_urlsafe(18))')
  generated=1
fi

body=$(python3 -c 'import json,sys; print(json.dumps({"email": sys.argv[1], "password": sys.argv[2], "email_confirm": True}))' "$email" "$password")
code=$(curl -s -o "$tmp/create.json" -w '%{http_code}' -X POST "$API_URL/auth/v1/admin/users" \
  -H "apikey: $SECRET_KEY" -H "Authorization: Bearer $SECRET_KEY" -H 'Content-Type: application/json' -d "$body")

if [ "$code" = "200" ]; then
  user_id=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["id"])' "$tmp/create.json")
  echo "account created: $user_id"
elif [ "$code" = "422" ]; then
  user_id=$(db "select id from auth.users where email = '${email//\'/\'\'}'")
  [ -n "$user_id" ] || { echo "create failed (422) and the email is not in auth.users"; cat "$tmp/create.json"; exit 1; }
  echo "account already existed: $user_id (password unchanged)"
  generated=""
else
  echo "create failed: HTTP $code"; cat "$tmp/create.json"; exit 1
fi

rpc=$(python3 -c 'import json,sys; print(json.dumps({"p_user_id": sys.argv[1], "p_first_name": sys.argv[2], "p_last_name": sys.argv[3], "p_roles": ["admin"]}))' "$user_id" "$first_name" "$last_name")
code=$(curl -s -o "$tmp/rpc.json" -w '%{http_code}' -X POST "$API_URL/rest/v1/rpc/create_user_profile" \
  -H "apikey: $SECRET_KEY" -H "Authorization: Bearer $SECRET_KEY" -H 'Content-Type: application/json' -d "$rpc")
case "$code" in
  204|200) echo "profile and admin role created" ;;
  409)     echo "profile already existed (nothing changed)" ;;
  *)       echo "create_user_profile failed: HTTP $code"; cat "$tmp/rpc.json"; exit 1 ;;
esac

# The seed (supabase/seed.sql) runs before any account exists, so its clients and comments have no owner: adopt them.
# Only the seed rows (ids d0000000-…) and only the ones still without an owner.
db "update public.clients set responsible_id = '$user_id', created_by = '$user_id' where id::text like 'd0000000-%' and responsible_id is null and created_by is null; update public.client_comments set created_by = '$user_id' where client_id::text like 'd0000000-%' and created_by is null; update public.projects set responsible_id = '$user_id', created_by = '$user_id' where id::text like 'e0000000-%' and responsible_id is null; update public.project_status_history set changed_by = '$user_id' where project_id::text like 'e0000000-%' and changed_by is null; update public.project_visits set responsible_id = '$user_id', created_by = '$user_id' where project_id::text like 'e0000000-%' and responsible_id is null" >/dev/null
echo "seed clients adopted by the admin account"

echo "email: $email"
[ -z "$generated" ] || echo "password (local only, shown once): $password"
