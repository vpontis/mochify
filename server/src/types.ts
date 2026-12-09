import { z } from "zod";

export interface Env {
  DB: D1Database;
  AUDIO_BUCKET: R2Bucket;
  API_TOKEN: string;
  DEFAULT_USER_ID?: string;
}

export interface AppVariables {
  userId: string;
}

export const ExampleSchema = z.object({
  text: z.string(),
  translation: z.string().nullable().optional(),
});

export type Example = z.infer<typeof ExampleSchema>;

export const DeckPayloadSchema = z.object({
  id: z.string().min(1),
  name: z.string().min(1),
  dailyNewLimit: z.number().int().min(0).max(500).default(10),
  autoPlayAudio: z.boolean().default(true),
  sortOrder: z.number().int().default(0),
  archived: z.boolean().default(false),
  createdAt: z.number().int(),
  updatedAt: z.number().int(),
  deletedAt: z.number().int().nullable().optional(),
});

export type DeckPayload = z.infer<typeof DeckPayloadSchema>;

export const CardPayloadSchema = z.object({
  id: z.string().min(1),
  deckId: z.string().min(1),
  front: z.string().min(1),
  back: z.string().min(1),
  examples: z.array(ExampleSchema).nullable().optional(),
  notes: z.string().nullable().optional(),
  audioText: z.string().nullable().optional(),
  audioKey: z.string().nullable().optional(),
  imageKey: z.string().nullable().optional(),
  tags: z.array(z.string()).default([]),
  suspended: z.boolean().default(false),
  createdAt: z.number().int(),
  updatedAt: z.number().int(),
  deletedAt: z.number().int().nullable().optional(),
});

export type CardPayload = z.infer<typeof CardPayloadSchema>;

export const CardSRSPayloadSchema = z.object({
  cardId: z.string().min(1),
  direction: z.enum(["forward", "reverse"]).default("forward"),
  state: z.enum(["new", "learning", "review", "relearning"]),
  dueAt: z.number().int().nullable().optional(),
  stability: z.number(),
  difficulty: z.number(),
  elapsedDays: z.number().int(),
  scheduledDays: z.number().int(),
  reps: z.number().int(),
  lapses: z.number().int(),
  lastReviewAt: z.number().int().nullable().optional(),
  buriedUntil: z.number().int().nullable().optional(),
  updatedAt: z.number().int(),
});

export type CardSRSPayload = z.infer<typeof CardSRSPayloadSchema>;

export const ReviewLogPayloadSchema = z.object({
  id: z.string().min(1),
  cardId: z.string().min(1),
  direction: z.enum(["forward", "reverse"]).default("forward"),
  rating: z.number().int().min(1).max(4),
  reviewedAt: z.number().int(),
  elapsedDays: z.number().int(),
  scheduledDays: z.number().int(),
  stability: z.number(),
  difficulty: z.number(),
  state: z.enum(["new", "learning", "review", "relearning"]),
});

export type ReviewLogPayload = z.infer<typeof ReviewLogPayloadSchema>;

export const SyncRequestSchema = z.object({
  sinceSeq: z.number().int().min(0).default(0),
  mutations: z
    .object({
      decks: z.array(DeckPayloadSchema).default([]),
      cards: z.array(CardPayloadSchema).default([]),
      cardSrs: z.array(CardSRSPayloadSchema).default([]),
      reviewLogs: z.array(ReviewLogPayloadSchema).default([]),
    })
    .default({
      decks: [],
      cards: [],
      cardSrs: [],
      reviewLogs: [],
    }),
});

export type SyncRequest = z.infer<typeof SyncRequestSchema>;

export interface DeckDTO extends DeckPayload {
  syncSeq: number;
}

export interface CardDTO extends CardPayload {
  syncSeq: number;
}

export interface CardSRSDTO extends CardSRSPayload {
  syncSeq: number;
}

export interface SyncResponse {
  latestSeq: number;
  changes: {
    decks: DeckDTO[];
    cards: CardDTO[];
    cardSrs: CardSRSDTO[];
  };
}
