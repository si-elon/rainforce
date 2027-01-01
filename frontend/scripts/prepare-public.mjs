import { cp, mkdir } from "node:fs/promises";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { stat } from "node:fs/promises";

const here = dirname(fileURLToPath(import.meta.url));
const frontend = resolve(here, "..");
const source = resolve(frontend, "../rainforce/public");
await mkdir(resolve(frontend, "public"), { recursive: true });
try {
  await stat(source);
  await cp(source, resolve(frontend, "public"), { recursive: true });
} catch {
  // Docker builds use frontend/public directly.
}
