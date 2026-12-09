import { Hono } from "hono";
import { z } from "zod";
import { applyMutations, listCards, listDecks } from "../db";
import {
  CardPayloadSchema,
  DeckPayloadSchema,
  type AppVariables,
  type Env,
} from "../types";

export const adminRoutes = new Hono<{
  Bindings: Env;
  Variables: AppVariables;
}>();

adminRoutes.get("/decks", async (c) => {
  const userId = c.get("userId");
  const decks = await listDecks(c.env.DB, userId);
  return c.json({ decks });
});

adminRoutes.post("/decks", async (c) => {
  const body = await c.req.json().catch(() => null);
  const parsed = DeckPayloadSchema.safeParse(body);
  if (!parsed.success) {
    return c.json(
      { error: "Invalid deck payload", details: parsed.error.flatten() },
      400,
    );
  }

  const userId = c.get("userId");
  const latestSeq = await applyMutations({
    db: c.env.DB,
    userId,
    decks: [parsed.data],
  });

  return c.json({ deck: { ...parsed.data, syncSeq: latestSeq }, latestSeq });
});

adminRoutes.get("/cards", async (c) => {
  const userId = c.get("userId");
  const deckId = c.req.query("deckId") || undefined;
  const missingAudioOnly = c.req.query("missingAudio") === "1";

  const cards = await listCards({
    db: c.env.DB,
    userId,
    deckId,
    missingAudioOnly,
  });

  return c.json({ cards });
});

const BatchCardsSchema = z.object({
  cards: z.array(CardPayloadSchema).min(1).max(2000),
});

adminRoutes.post("/cards/batch", async (c) => {
  const body = await c.req.json().catch(() => null);
  const parsed = BatchCardsSchema.safeParse(body);
  if (!parsed.success) {
    return c.json(
      { error: "Invalid cards batch payload", details: parsed.error.flatten() },
      400,
    );
  }

  const userId = c.get("userId");
  const latestSeq = await applyMutations({
    db: c.env.DB,
    userId,
    cards: parsed.data.cards,
  });

  return c.json({
    upserted: parsed.data.cards.length,
    latestSeq,
  });
});
