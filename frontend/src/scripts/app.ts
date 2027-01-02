import "../styles.css";

type Health = {
  ok: boolean;
};

type PlanTask = {
  title: string;
  completed: boolean;
};

type PlanDay = {
  day: number;
  phase: string;
  focus: string;
  mathTopic: string;
  readingTopic: string;
  tasks: PlanTask[];
};

type Plan = {
  days?: PlanDay[];
  todayDay?: number;
};

type Counts = Record<string, number>;

const root = document.querySelector<HTMLElement>("#app");

function makeElement<K extends keyof HTMLElementTagNameMap>(
  tag: K,
  className: string,
  text: string,
): HTMLElementTagNameMap[K] {
  const element = document.createElement(tag);
  element.className = className;
  element.textContent = text;
  return element;
}

async function getJson<T>(path: string): Promise<T> {
  const response = await fetch(path, {
    headers: { Accept: "application/json" },
    signal: AbortSignal.timeout(10000),
  });
  if (!response.ok) {
    throw new Error(`The server returned ${response.status} for ${path}.`);
  }
  return response.json() as Promise<T>;
}

function setLoading() {
  if (!root) return;
  root.setAttribute("aria-busy", "true");
  root.replaceChildren(
    makeElement("p", "eyebrow", "Rainforce"),
    makeElement("h1", "", "Opening your study workspace"),
    makeElement("p", "muted", "Loading your study workspace…"),
  );
}

function renderError(error: unknown) {
  if (!root) return;
  root.removeAttribute("aria-busy");
  const panel = makeElement("section", "panel error-panel", "");
  panel.setAttribute("aria-labelledby", "load-error-title");
  const heading = makeElement("h2", "", "Rainforce could not load its data");
  heading.id = "load-error-title";
  const message = makeElement(
    "p",
    "muted",
    error instanceof Error ? error.message : "The server could not be reached.",
  );
  const hint = makeElement(
    "p",
    "muted",
    "Check that Rainforce's local services are running, then try again.",
  );
  const retry = makeElement("button", "retry-button", "Try again");
  retry.type = "button";
  retry.addEventListener("click", () => void load());
  panel.append(heading, message, hint, retry);
  root.replaceChildren(
    makeElement("p", "eyebrow", "Rainforce"),
    makeElement("h1", "", "Study workspace"),
    panel,
  );
}

function renderDashboard(health: Health, counts: Counts, plan: Plan) {
  if (!root) return;
  root.removeAttribute("aria-busy");

  const brand = document.createElement("div");
  brand.className = "brand";
  brand.append(makeElement("span", "brand-mark", "R"), makeElement("span", "", "Rainforce"));

  const status = makeElement("div", "status-row", "");
  status.setAttribute("aria-label", "Application status");
  const pill = makeElement("span", "status-pill", "");
  pill.dataset.state = health.ok ? "ok" : "error";
  pill.append(makeElement("span", "status-dot", ""), document.createTextNode("Rainforce connected"));
  status.append(pill);

  const heading = makeElement("h1", "", "Your study workspace");
  const intro = makeElement(
    "p",
    "intro",
    "Your Rainforce workspace is ready. Here is the learning data currently available.",
  );

  const panel = makeElement("section", "panel", "");
  panel.setAttribute("aria-labelledby", "overview-title");
  const panelHeading = makeElement("h2", "", "Learning overview");
  panelHeading.id = "overview-title";
  const today = plan.days?.find((day) => day.day === plan.todayDay);
  panel.append(
    panelHeading,
    makeElement("p", "muted", today ? `Day ${today.day} · ${today.phase}` : `Study day ${plan.todayDay || 1}`),
  );
  if (today) {
    panel.append(
      makeElement("p", "day-focus", today.focus),
      makeElement("p", "muted", `Math: ${today.mathTopic} · Reading & Writing: ${today.readingTopic}`),
    );
  }

  const stats = makeElement("div", "stats", "");
  stats.setAttribute("aria-label", "Available learning data");
  for (const [key, label] of [
    ["days", "Study days"],
    ["topics", "Topics"],
    ["tasks", "Tasks"],
    ["questions", "Questions"],
    ["vocabulary", "Vocabulary items"],
  ]) {
    const card = makeElement("div", "stat-card", "");
    card.append(
      makeElement("span", "stat-value", String(counts[key] ?? 0)),
      makeElement("span", "stat-label", label),
    );
    stats.append(card);
  }

  const availableDays = Array.isArray(plan.days) ? plan.days.length : 0;
  const emptyState = makeElement(
    "p",
    "empty-state",
    availableDays === 0
      ? "The study plan is empty."
      : `${availableDays} study days are ready.`,
  );
  panel.append(stats);
  if (today?.tasks.length) {
    const taskHeading = makeElement("h2", "task-heading", "Today's tasks");
    const taskList = makeElement("ul", "task-list", "");
    for (const task of today.tasks) {
      taskList.append(makeElement("li", task.completed ? "task completed" : "task", task.title));
    }
    panel.append(taskHeading, taskList);
  }
  panel.append(emptyState);
  root.replaceChildren(brand, status, heading, intro, panel);
}

async function load() {
  if (!root) return;
  setLoading();
  try {
    const [health, counts, plan] = await Promise.all([
      getJson<Health>("/api/health"),
      getJson<Counts>("/api/counters"),
      getJson<Plan>("/api/plan"),
    ]);
    if (!health.ok) throw new Error("Rainforce could not reach its saved data.");
    renderDashboard(health, counts, plan);
  } catch (error) {
    renderError(error);
  }
}

void load();
