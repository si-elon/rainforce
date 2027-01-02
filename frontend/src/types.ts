export type Health = {
  ok: boolean;
};

export type PlanTask = {
  title: string;
  completed: boolean;
};

export type PlanDay = {
  day: number;
  phase: string;
  focus: string;
  mathTopic: string;
  readingTopic: string;
  tasks: PlanTask[];
};

export type Plan = {
  days?: PlanDay[];
  todayDay?: number;
};

export type Counts = Record<string, number>;
