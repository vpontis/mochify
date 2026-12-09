import { Hono } from "hono";
import { adminRoutes } from "./routes/admin";
import { audioRoutes } from "./routes/audio";
import { syncRoutes } from "./routes/sync";
import type { AppVariables, Env } from "./types";

export const app = new Hono<{ Bindings: Env; Variables: AppVariables }>();

app.get("/health", (c) => c.json({ ok: true, service: "mochify-server" }));

// Bearer token authentication for all /api/* routes
app.use("/api/*", async (c, next) => {
  const expectedToken = c.env.API_TOKEN;
  if (!expectedToken) {
    return c.json({ error: "Server API_TOKEN is not configured" }, 500);
  }

  const authHeader = c.req.header("Authorization") ?? "";
  const token = authHeader.startsWith("Bearer ") ? authHeader.slice(7) : "";

  if (!token || token !== expectedToken) {
    return c.json({ error: "Unauthorized" }, 401);
  }

  c.set("userId", c.env.DEFAULT_USER_ID || "victor");
  await next();
});

app.route("/api/sync", syncRoutes);
app.route("/api/audio", audioRoutes);
app.route("/api", adminRoutes);

export default app;
