# Optional personal Cloudflare relay

Leave RELAY_BRIDGE_HOST unset for a LAN-only build. Use a separate personal Cloudflare login with one account, your own Apple signing team and a private workers.dev subdomain. Never use a company profile. Building the apps does not deploy anything.

## Set up once

Use Node 22.12+ with npm and run from the repository root. Skip profile creation if already authenticated. Check the email and account against the personal dashboard before continuing.

```sh
(cd Cloud && npm ci)
Cloud/node_modules/.bin/cf auth create relay-personal
Cloud/node_modules/.bin/cf auth activate relay-personal Cloud
Cloud/node_modules/.bin/cf auth whoami --profile relay-personal
```

## Enroll and deploy

Build the current Mac app using the handoff guide and pair locally first. Run the installed helper under the sharing user's login. Replace both placeholders with the expected personal values in your shell. Keep them out of source control.

```sh
export RELAY_ACCOUNT_ID='personal-account-id'
export RELAY_PERSONAL_EMAIL='personal-login-email'
mkdir -p .build
(umask 077; /Applications/Relay.app/Contents/Helpers/relay-host -enroll > .build/mac.enrollment.json)
bash Cloud/deploy.sh "$PWD/.build/mac.enrollment.json"
```

The script checks the profile, performs a dry run and deploys relay-bridge with an ACCESS secret. Register a personal workers.dev subdomain if prompted. Use a dedicated account where this Worker name is unused on first deploy. Usage may count toward Workers and Durable Objects limits or charges.

Each deployment **replaces the complete enrollment list**. Pass absolute paths for all desired computers together. Enrollment files contain hashed role verifiers. Keep these private. After a pairing reset, regenerate the file and redeploy. To revoke a phone, reset the host pairing too. Removing cloud access alone leaves LAN pairing valid.

## Connect

- Rebuild the Mac with `RELAY_BRIDGE_HOST=relay-bridge.YOUR-SUBDOMAIN.workers.dev bash setup-mac.sh` using the actual lowercase hostname printed by deployment, without a scheme or path. Keep your signing identity consistent. Install the result and enable Sharing and Remote access. Remote access defaults on for configured builds. Turning it off restarts sharing locally.
- In the Relay iOS target's Build Settings add a user-defined setting `RELAY_BRIDGE_HOST` with the same hostname for the configuration you run. Keep the personal setting out of commits. Alternatively pass it on the xcodebuild command line. Existing pairings work. Pair each computer separately.
- For the Windows helper use `-enroll` under the same Windows login, save stdout as UTF-8 without BOM, include that file in the deployment, and add `-bridge wss://relay-bridge.YOUR-SUBDOMAIN.workers.dev` to the normal host command.

## Route and verification

The phone tries pinned TLS to the saved private address first. If the first frame takes over about 2.25 seconds or the connection fails, it tries the Worker. Switching between Wi-Fi and cellular starts a fresh local attempt and mutes the mic. Update the pairing after LAN address changes. Check the Mac session label on home Wi-Fi and again with phone Wi-Fi off. Confirm that closing the viewer stops speech and restores input. Never port-forward the host.

The host keeps an outbound WebSocket open while remote access is enabled. Direct sessions send no frames or audio through it. The Worker authenticates role-specific HMAC credentials against SHA-256 verifiers and joins sockets in a Durable Object. The endpoints exchange fresh random values and derive directional AES-GCM keys using HKDF and the pairing secret. Cloudflare sees connection metadata, message timing and sizes. Neither the pairing secret nor plaintext desktop or microphone data is sent to the Worker. Recorded traffic is not protected against later compromise of the pairing secret. Remote video uses JPEG at up to 8 fps and audio uses PCM, so cellular data use can be substantial.

Run the host tests in HANDOFF.md first. TestDeployedBridge requires a separate synthetic enrollment, BRIDGE_TEST_URL and BRIDGE_TEST_TOKEN_FILE. Use an isolated test deployment with no active host. Never pass a live pairing token to fixtures or replace a live access list for testing.
