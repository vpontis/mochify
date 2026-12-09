import { Hono } from "hono";
import type { AppVariables, Env } from "../types";

export const audioRoutes = new Hono<{
  Bindings: Env;
  Variables: AppVariables;
}>();

const VALID_KEY_PATTERN = /^[a-f0-9]{16,64}\.(mp3|m4a|opus)$/;

function resolveObjectKey(rawKey: string): string | null {
  if (!VALID_KEY_PATTERN.test(rawKey)) {
    return null;
  }
  return `audio/${rawKey}`;
}

audioRoutes.on("HEAD", "/:key", async (c) => {
  const objectKey = resolveObjectKey(c.req.param("key"));
  if (!objectKey) {
    return c.body(null, 400);
  }

  const head = await c.env.AUDIO_BUCKET.head(objectKey);
  if (!head) {
    return c.body(null, 404);
  }

  return c.body(null, 200, {
    "Content-Length": String(head.size),
    "Content-Type": head.httpMetadata?.contentType ?? "audio/mpeg",
    ETag: head.httpEtag,
  });
});

audioRoutes.put("/:key", async (c) => {
  const objectKey = resolveObjectKey(c.req.param("key"));
  if (!objectKey) {
    return c.json({ error: "Invalid audio key format" }, 400);
  }

  const bytes = await c.req.arrayBuffer();
  if (bytes.byteLength === 0) {
    return c.json({ error: "Empty audio body" }, 400);
  }

  const contentType = c.req.header("Content-Type") || "audio/mpeg";
  await c.env.AUDIO_BUCKET.put(objectKey, bytes, {
    httpMetadata: {
      contentType,
      cacheControl: "private, max-age=31536000, immutable",
    },
  });

  return c.json({
    key: c.req.param("key"),
    size: bytes.byteLength,
  });
});

audioRoutes.get("/:key", async (c) => {
  const objectKey = resolveObjectKey(c.req.param("key"));
  if (!objectKey) {
    return c.json({ error: "Invalid audio key format" }, 400);
  }

  const object = await c.env.AUDIO_BUCKET.get(objectKey);
  if (!object) {
    return c.json({ error: "Audio not found" }, 404);
  }

  const headers = new Headers();
  headers.set("Content-Type", object.httpMetadata?.contentType ?? "audio/mpeg");
  headers.set("Cache-Control", "private, max-age=31536000, immutable");
  headers.set("Content-Length", String(object.size));
  headers.set("ETag", object.httpEtag);

  return new Response(object.body, { status: 200, headers });
});
