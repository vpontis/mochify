export interface ExampleItem {
  text: string;
  translation?: string | null;
}

export interface ServerDeck {
  id: string;
  name: string;
  dailyNewLimit: number;
  autoPlayAudio: boolean;
  sortOrder: number;
  archived: boolean;
  createdAt: number;
  updatedAt: number;
  deletedAt?: number | null;
  syncSeq?: number;
}

export interface ServerCard {
  id: string;
  deckId: string;
  front: string;
  back: string;
  examples?: ExampleItem[] | null;
  notes?: string | null;
  audioText?: string | null;
  audioKey?: string | null;
  imageKey?: string | null;
  tags: string[];
  suspended: boolean;
  createdAt: number;
  updatedAt: number;
  deletedAt?: number | null;
  syncSeq?: number;
}

export class MochifyServerClient {
  private readonly baseUrl: string;
  private readonly apiToken: string;

  constructor({
    baseUrl,
    apiToken,
  }: {
    baseUrl: string;
    apiToken: string;
  }) {
    this.baseUrl = baseUrl.replace(/\/+$/, "");
    this.apiToken = apiToken;
  }

  private authHeaders(extra?: Record<string, string>): Record<string, string> {
    return {
      Authorization: `Bearer ${this.apiToken}`,
      ...extra,
    };
  }

  private async requestJSON<T>(
    path: string,
    init?: RequestInit,
  ): Promise<T> {
    const res = await fetch(`${this.baseUrl}${path}`, {
      ...init,
      headers: this.authHeaders({
        "Content-Type": "application/json",
        ...(init?.headers as Record<string, string> | undefined),
      }),
    });

    if (!res.ok) {
      const text = await res.text();
      throw new Error(
        `Server ${init?.method ?? "GET"} ${path} failed (${res.status}): ${text}`,
      );
    }

    return (await res.json()) as T;
  }

  async listDecks(): Promise<ServerDeck[]> {
    const data = await this.requestJSON<{ decks: ServerDeck[] }>("/api/decks");
    return data.decks;
  }

  async upsertDeck(deck: ServerDeck): Promise<ServerDeck> {
    const data = await this.requestJSON<{ deck: ServerDeck }>("/api/decks", {
      method: "POST",
      body: JSON.stringify(deck),
    });
    return data.deck;
  }

  async listCards({
    deckId,
    missingAudio = false,
  }: {
    deckId?: string;
    missingAudio?: boolean;
  } = {}): Promise<ServerCard[]> {
    const params = new URLSearchParams();
    if (deckId) params.set("deckId", deckId);
    if (missingAudio) params.set("missingAudio", "1");
    const qs = params.toString() ? `?${params.toString()}` : "";
    const data = await this.requestJSON<{ cards: ServerCard[] }>(
      `/api/cards${qs}`,
    );
    return data.cards;
  }

  async upsertCardsBatch(
    cards: ServerCard[],
    chunkSize = 500,
  ): Promise<{ upserted: number; latestSeq: number }> {
    let upserted = 0;
    let latestSeq = 0;

    for (let i = 0; i < cards.length; i += chunkSize) {
      const chunk = cards.slice(i, i + chunkSize);
      const res = await this.requestJSON<{
        upserted: number;
        latestSeq: number;
      }>("/api/cards/batch", {
        method: "POST",
        body: JSON.stringify({ cards: chunk }),
      });
      upserted += res.upserted;
      latestSeq = res.latestSeq;
    }

    return { upserted, latestSeq };
  }

  async audioExists(key: string): Promise<boolean> {
    const res = await fetch(`${this.baseUrl}/api/audio/${key}`, {
      method: "HEAD",
      headers: this.authHeaders(),
    });
    return res.status === 200;
  }

  async uploadAudio({
    key,
    bytes,
    contentType = "audio/mpeg",
  }: {
    key: string;
    bytes: ArrayBuffer | Uint8Array<ArrayBuffer>;
    contentType?: string;
  }): Promise<{ key: string; size: number }> {
    const res = await fetch(`${this.baseUrl}/api/audio/${key}`, {
      method: "PUT",
      headers: this.authHeaders({ "Content-Type": contentType }),
      body: bytes,
    });

    if (!res.ok) {
      const text = await res.text();
      throw new Error(
        `Audio upload PUT /api/audio/${key} failed (${res.status}): ${text}`,
      );
    }

    return (await res.json()) as { key: string; size: number };
  }
}
