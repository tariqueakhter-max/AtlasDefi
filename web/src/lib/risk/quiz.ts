import { RiskProfile, profileById, profiles } from "./profiles";

export interface QuizOption {
  id: string;
  label: string;
  /** Higher means more risk tolerance. */
  score: number;
  /** When true, the answer forces the most conservative profile regardless of the total. */
  capsToGuard?: boolean;
}

export interface QuizQuestion {
  id: string;
  question: string;
  help?: string;
  options: QuizOption[];
}

export const quiz: QuizQuestion[] = [
  {
    id: "horizon",
    question: "When do you expect to need this money back?",
    options: [
      { id: "weeks", label: "Within a few weeks", score: 0, capsToGuard: true },
      { id: "months", label: "In 3 to 12 months", score: 1 },
      { id: "years", label: "Longer than a year", score: 2 },
    ],
  },
  {
    id: "drawdown",
    question: "If this position was down 10% for a month, what would you do?",
    options: [
      {
        id: "panic",
        label: "Withdraw everything immediately",
        score: 0,
        capsToGuard: true,
      },
      { id: "worry", label: "Worry, but wait it out", score: 1 },
      { id: "calm", label: "Treat it as normal and maybe add more", score: 2 },
    ],
  },
  {
    id: "share",
    question: "How much of your savings is this deposit?",
    options: [
      { id: "most", label: "Most of it", score: 0, capsToGuard: true },
      { id: "some", label: "A meaningful part", score: 1 },
      { id: "little", label: "A small part I can afford to lose", score: 2 },
    ],
  },
  {
    id: "experience",
    question: "How much DeFi have you used before?",
    help: "This only affects guidance, not fees or access.",
    options: [
      { id: "none", label: "This is my first time", score: 0 },
      { id: "some", label: "I have swapped or staked a few times", score: 1 },
      { id: "lots", label: "I use lending and LPs regularly", score: 2 },
    ],
  },
  {
    id: "understanding",
    question: "Which statement do you agree with?",
    options: [
      {
        id: "guarantee",
        label: "I expect my deposit to be protected from loss",
        score: 0,
        capsToGuard: true,
      },
      {
        id: "mostly",
        label: "I accept small losses but not large ones",
        score: 1,
      },
      {
        id: "aware",
        label:
          "I understand a protocol failure could cost me a large part of this deposit",
        score: 2,
      },
    ],
  },
];

export type QuizAnswers = Record<string, string>;

export interface QuizResult {
  profile: RiskProfile;
  score: number;
  maxScore: number;
  /** Set when a single answer forced the conservative profile. */
  cappedReasons: string[];
  answered: number;
}

/**
 * Maps quiz answers to a profile. Any single "I can't afford to lose this" style answer pins the
 * result to Guard, no matter how adventurous the other answers are.
 */
export function evaluateQuiz(answers: QuizAnswers): QuizResult {
  let score = 0;
  const cappedReasons: string[] = [];
  let answered = 0;

  for (const question of quiz) {
    const option = question.options.find(
      (candidate) => candidate.id === answers[question.id],
    );
    if (!option) continue;
    answered += 1;
    score += option.score;
    if (option.capsToGuard)
      cappedReasons.push(`${question.question} — “${option.label}”`);
  }

  const maxScore = quiz.length * 2;
  if (cappedReasons.length > 0) {
    return {
      profile: profileById("guard"),
      score,
      maxScore,
      cappedReasons,
      answered,
    };
  }

  const ratio = answered === 0 ? 0 : score / (answered * 2);
  const profile =
    ratio >= 0.8 ? profiles[2] : ratio >= 0.5 ? profiles[1] : profiles[0];
  return { profile, score, maxScore, cappedReasons, answered };
}
