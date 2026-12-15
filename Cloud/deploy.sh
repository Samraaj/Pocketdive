#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
: "${RELAY_ACCOUNT_ID:?Set the expected personal account ID explicitly}"
: "${RELAY_PERSONAL_EMAIL:?Set the personal account login explicitly}"
export RELAY_PERSONAL_PROFILE=relay-personal
unset CLOUDFLARE_API_TOKEN CLOUDFLARE_API_KEY CLOUDFLARE_EMAIL CLOUDFLARE_ACCOUNT_ID
cf_bin=./node_modules/.bin/cf
(cd .. && Cloud/node_modules/.bin/cf auth whoami --profile relay-personal) | node --input-type=module -e '
import fs from "node:fs";
const a=JSON.parse(fs.readFileSync(0,"utf8"))
if(!a.authenticated || !a.tokenValid || a.email!==process.env.RELAY_PERSONAL_EMAIL ||
   a.accounts.length!==1 || a.accounts[0].id!==process.env.RELAY_ACCOUNT_ID) {
  throw new Error("Personal account mismatch. Aborting.")
}'
dir=$(mktemp -d)
trap 'unlink "$dir/access.json" 2>/dev/null || true; rmdir "$dir"' EXIT
node --input-type=module - "$@" > "$dir/access.json" <<'JS'
import fs from "node:fs"
const entries=process.argv.slice(2).map(f=>JSON.parse(fs.readFileSync(f,"utf8")))
if(!entries.length || entries.some(e=>!['host','phone'].every(r=>/^[a-f0-9]{64}$/.test(e[r])))) throw Error("Provide one or more -enroll files")
console.log(JSON.stringify({ACCESS:JSON.stringify(entries.map(({host,phone})=>({host,phone})))}))
JS
"$cf_bin" deploy --profile relay-personal --dry-run --secrets-file "$dir/access.json"
"$cf_bin" deploy --profile relay-personal --secrets-file "$dir/access.json"
