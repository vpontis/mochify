import { Hono } from "hono";
import { applyMutations, pullChanges } from "../db";
import {
  SyncRequestSchema,
  type AppVariables,
  type Env,
} from "../types";

export const syncRoutes = new Hono<{
  Bindings: Env;
  Variables: AppVariables;
}>();

syncRoutes.post("/", async (c) => {
  const body = await c.req.json().catch(() => null);
  const parsed = SyncRequestSchema.safeParse(body);
  if (!parsed.success) {
    return c.json(
      { error: "Invalid sync payload", details: parsed.error.flatten() },
      400,
    );
  }

  const userId = c.get("userId");
  const { sinceSeq, mutations } = parsed.data;

  await applyMutations({
    db: c.env.DB,
    userId,
    decks: mutations.decks,
    cards: mutations.cards,
    cardSrs: mutations.cardSrs,
    reviewLogs: mutations.reviewLogs,
  });

  const response = await pullChanges({
    db: c.env.DB,
    userId,
    sinceSeq,
  });

  return c.json(response);
});
