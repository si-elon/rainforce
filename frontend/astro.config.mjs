import { defineConfig } from "astro/config";
import node from "@astrojs/node";

export default defineConfig({
  output: "server",
  adapter: node({ mode: "standalone" }),
  server: {
    host: process.env.FRONTEND_HOST || "0.0.0.0",
    port: Number(process.env.FRONTEND_PORT || 4321),
  },
});
