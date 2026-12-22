import { defineConfig } from "@neon/config/v1";

export default defineConfig({
  // Declare your Neon services here
  auth: true,
  buckets: {
    // Private, operator-only: encrypted off-Neon database dumps written
    // by scripts/backup-dump.mjs. Never served to app clients.
    "dukenyi-backups": {},
  },
  functions: {
    api: {
      name: "dukenyi api",
      source: "src/index.ts",
      env: {
        OWNER_ALLOWLIST: { value: process.env.OWNER_ALLOWLIST, required: true },
        ADMIN_EMAIL: { value: process.env.ADMIN_EMAIL, required: true },
        APP_ORIGIN: { value: process.env.APP_ORIGIN, required: false },
      },
    },
  },
  // Branch policy: per-branch tuning
  branch: (branch) => {
    if (branch.isDefault) {
      // Default branch: no overrides, uses project defaults
      return {};
    }
    if (!branch.exists) {
      // New non-default branches: auto-expire
      // Run `neon checkout <name>` to create a new branch with these settings
      return { ttl: "7d" };
    }
    // Existing branch: no changes
    return {};
  },
});
