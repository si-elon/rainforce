import { writeFile } from "node:fs/promises";
import { resolve } from "node:path";
import { fileURLToPath } from "node:url";

const here = new URL(".", import.meta.url);
const contentDir = process.env.RAINFORCE_CONTENT_DIR
  || fileURLToPath(new URL("../../rainforce/data/", here));
const load = (file) => import(`file://${resolve(contentDir, file)}`);

const [{ CAMPAIGN, DAY_PLAN }, { TOPICS, QUESTIONS }, { VOCABULARY }] = await Promise.all([
  load("plan.ts"),
  load("curriculum.ts"),
  load("vocabulary.ts"),
]);

const seed = {
  campaign: CAMPAIGN,
  days: DAY_PLAN,
  topics: TOPICS.map((topic) => ({
    id: topic.id,
    subject: topic.subject,
    domain: topic.domain,
    title: topic.title,
    skills: topic.skills,
    prerequisites: topic.prerequisites,
    summary: topic.summary,
    content: topic,
  })),
  questions: QUESTIONS.map((question) => ({
    id: question.id,
    topicId: question.topicId,
    domain: question.domain,
    difficulty: question.difficulty,
    stem: question.stem,
    passage: question.passage || "",
    choices: question.choices,
    answer: question.answer,
    explanation: question.explanation,
    distractors: question.distractors,
    hints: question.hints,
    seconds: question.seconds,
    type: question.type || "mcq",
  })),
  vocabulary: VOCABULARY,
};

const output = resolve(fileURLToPath(here), "../content-seed.json");
await writeFile(output, JSON.stringify(seed));
console.log(`Exported ${seed.topics.length} topics, ${seed.questions.length} questions, and ${seed.vocabulary.length} vocabulary entries.`);
