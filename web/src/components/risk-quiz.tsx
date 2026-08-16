"use client";

import { useMemo, useState } from "react";

import { QuizAnswers, evaluateQuiz, quiz } from "@/lib/risk/quiz";
import { RiskProfile } from "@/lib/risk/profiles";

export function RiskQuiz({
  onComplete,
}: {
  onComplete: (profile: RiskProfile, cappedReasons: string[]) => void;
}) {
  const [answers, setAnswers] = useState<QuizAnswers>({});
  const result = useMemo(() => evaluateQuiz(answers), [answers]);
  const complete = result.answered === quiz.length;

  return (
    <div className="space-y-4">
      <div>
        <h2 className="text-xl font-bold">Five questions before you deposit</h2>
        <p className="mt-1 text-sm muted">
          This picks a risk profile and the caps that go with it. Answer
          honestly — a cautious answer pins you to the most conservative
          profile, and nothing here unlocks higher fees or gates.
        </p>
      </div>

      {quiz.map((question, index) => (
        <div key={question.id} className="card card-muted">
          <p className="text-sm font-semibold">
            {index + 1}. {question.question}
          </p>
          {question.help ? (
            <p className="mt-1 text-xs muted">{question.help}</p>
          ) : null}
          <div className="mt-3 grid gap-2 sm:grid-cols-3">
            {question.options.map((option) => {
              const selected = answers[question.id] === option.id;
              return (
                <button
                  key={option.id}
                  className="btn btn-ghost h-full whitespace-normal text-left"
                  style={
                    selected
                      ? {
                          borderColor: "var(--accent-strong)",
                          background: "rgba(16,185,129,0.12)",
                        }
                      : undefined
                  }
                  onClick={() =>
                    setAnswers((current) => ({
                      ...current,
                      [question.id]: option.id,
                    }))
                  }
                >
                  {option.label}
                </button>
              );
            })}
          </div>
        </div>
      ))}

      <div className="card flex flex-col gap-3 sm:flex-row sm:items-center sm:justify-between">
        <div>
          <p className="label">Suggested profile</p>
          <p className="text-lg font-bold">
            {complete
              ? result.profile.name
              : `${result.answered}/${quiz.length} answered`}
          </p>
          {complete ? (
            <p className="text-sm muted">
              {result.cappedReasons.length > 0
                ? "Pinned to Guard because of your answer about needing this money or expecting protection."
                : result.profile.oneLiner}
            </p>
          ) : null}
        </div>
        <button
          className="btn btn-primary"
          disabled={!complete}
          onClick={() => onComplete(result.profile, result.cappedReasons)}
        >
          Continue
        </button>
      </div>
    </div>
  );
}
