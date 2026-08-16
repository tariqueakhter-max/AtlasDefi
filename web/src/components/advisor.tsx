"use client";

import { useEffect, useState } from "react";

import { RiskProfile } from "@/lib/risk/profiles";

const SUGGESTIONS = [
  "Can I lose my money here?",
  "What exactly do you charge me?",
  "Where does the yield actually come from?",
  "What happens if I need to withdraw tomorrow?",
];

interface AdvisorAnswer {
  answer: string;
  source: "model" | "rules";
  model?: string;
  degraded?: string;
}

export function Advisor({
  profile,
  amount,
  assetSymbol,
  chainName,
}: {
  profile: RiskProfile;
  amount: number;
  assetSymbol: string;
  chainName: string;
}) {
  const [question, setQuestion] = useState("");
  const [answer, setAnswer] = useState<AdvisorAnswer | undefined>();
  const [error, setError] = useState<string | undefined>();
  const [pending, setPending] = useState(false);
  const [aiConfigured, setAiConfigured] = useState<boolean | undefined>();

  useEffect(() => {
    fetch("/api/advisor")
      .then((response) => response.json())
      .then((body: { aiConfigured: boolean }) =>
        setAiConfigured(body.aiConfigured),
      )
      .catch(() => setAiConfigured(false));
  }, []);

  async function ask(text: string) {
    if (!text.trim()) return;
    setPending(true);
    setError(undefined);
    try {
      const response = await fetch("/api/advisor", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({
          question: text,
          profileId: profile.id,
          amount: amount > 0 ? amount : undefined,
          assetSymbol,
          chainName,
        }),
      });
      const body = await response.json();
      if (!response.ok)
        throw new Error(body.error ?? "the advisor is unavailable");
      setAnswer(body as AdvisorAnswer);
    } catch (cause) {
      setError(
        cause instanceof Error ? cause.message : "the advisor is unavailable",
      );
    } finally {
      setPending(false);
    }
  }

  return (
    <div className="card space-y-3">
      <div className="flex items-center justify-between gap-2">
        <h3 className="font-bold">Ask the advisor</h3>
        <span className="pill muted">
          {aiConfigured === undefined
            ? "checking…"
            : aiConfigured
              ? answer?.source === "rules"
                ? "risk engine"
                : "AI + risk engine"
              : "risk engine only"}
        </span>
      </div>

      <p className="text-xs muted">
        Answers are grounded in the same deterministic risk engine the app uses
        — the model can only explain those numbers, never set them, and it can
        never move your funds or see your keys.
      </p>

      <div className="flex flex-wrap gap-2">
        {SUGGESTIONS.map((suggestion) => (
          <button
            key={suggestion}
            className="pill"
            onClick={() => {
              setQuestion(suggestion);
              void ask(suggestion);
            }}
          >
            {suggestion}
          </button>
        ))}
      </div>

      <form
        className="flex gap-2"
        onSubmit={(event) => {
          event.preventDefault();
          void ask(question);
        }}
      >
        <input
          className="input !py-2.5 !text-base"
          placeholder="Ask anything about risk, fees or withdrawals"
          value={question}
          maxLength={500}
          onChange={(event) => setQuestion(event.target.value)}
        />
        <button
          className="btn btn-primary"
          disabled={pending || question.trim().length === 0}
        >
          {pending ? "Thinking…" : "Ask"}
        </button>
      </form>

      {answer ? (
        <div className="card card-muted !p-4 text-sm">
          <p className="whitespace-pre-line">{answer.answer}</p>
          <p className="mt-3 text-xs muted">
            {answer.degraded
              ? answer.degraded
              : answer.source === "model"
                ? `Answered by ${answer.model}, grounded in the risk engine.`
                : "Answered by the deterministic risk engine (no AI key configured)."}
          </p>
        </div>
      ) : null}

      {error ? (
        <p className="text-xs" style={{ color: "var(--danger)" }}>
          {error}
        </p>
      ) : null}
    </div>
  );
}
