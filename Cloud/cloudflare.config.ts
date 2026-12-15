import { bindings, defineConfig, exports as workerExports } from "cf/config";
import * as entrypoint from "./worker.js" with { type: "cf-worker" };

const name = "relay-bridge";
const accountId = process.env.RELAY_ACCOUNT_ID;
if (!accountId || !/^[0-9a-f]{32}$/.test(accountId) ||
    process.env.RELAY_PERSONAL_PROFILE !== "relay-personal") {
  throw new Error("Use the personal-only deploy script. No default account is allowed.");
}
export default defineConfig({
  accountId,
  worker: {
    name, entrypoint, compatibilityDate: "2026-12-14",
    workersDev: true,
    exports: { Room: workerExports.durableObject({ storage: "sqlite" }) },
    env: { ROOMS: bindings.durableObject({ worker: name, exportName: "Room" }) },
    observability: { enabled: true, headSamplingRate: 0.01, traces: {enabled:true, headSamplingRate:0.01} }
  }
});
