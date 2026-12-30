// The website and this API share one database and one database design:
// ../prisma/schema.prisma. The website owns it and applies its migrations;
// this API only reads that file to generate its database client. A copy is
// made next to this package so the client is generated into this package's
// own node_modules.
import { copyFileSync, existsSync, mkdirSync } from "node:fs";
import { spawnSync } from "node:child_process";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const source = join(root, "..", "prisma", "schema.prisma");
const target = join(root, "prisma", "schema.prisma");

if (!existsSync(source)) {
  console.error(`Shared database design not found at ${source}`);
  process.exit(1);
}
mkdirSync(dirname(target), { recursive: true });
copyFileSync(source, target);

const result = spawnSync("npx", ["prisma", "generate", "--schema", target], { stdio: "inherit", cwd: root });
process.exit(result.status ?? 1);
