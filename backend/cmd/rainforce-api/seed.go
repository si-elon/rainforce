package main

import (
	"context"
	"encoding/json"
	"fmt"
	"os"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
)

type campaignSeed struct {
	StartDate          string  `json:"startDate"`
	Deadline           string  `json:"deadline"`
	DailyTargetHours   float64 `json:"dailyTargetHours"`
	TargetTotal        int     `json:"targetTotal"`
	TargetReadingWrite int     `json:"targetReadingWriting"`
	TargetMath         int     `json:"targetMath"`
	AcceptableTotal    int     `json:"acceptableTotal"`
	StretchTotal       int     `json:"stretchTotal"`
}

type topicSeed struct {
	ID            string          `json:"id"`
	Subject       string          `json:"subject"`
	Domain        string          `json:"domain"`
	Title         string          `json:"title"`
	Skills        []string        `json:"skills"`
	Prerequisites []string        `json:"prerequisites"`
	Summary       string          `json:"summary"`
	Content       json.RawMessage `json:"content"`
}

type questionSeed struct {
	ID          string   `json:"id"`
	TopicID     string   `json:"topicId"`
	Domain      string   `json:"domain"`
	Difficulty  string   `json:"difficulty"`
	Stem        string   `json:"stem"`
	Passage     string   `json:"passage"`
	Choices     []string `json:"choices"`
	Answer      int      `json:"answer"`
	Explanation string   `json:"explanation"`
	Distractors []string `json:"distractors"`
	Hints       []string `json:"hints"`
	Seconds     int      `json:"seconds"`
	Type        string   `json:"type"`
}

type daySeed struct {
	Day     int    `json:"day"`
	Phase   string `json:"phase"`
	Math    string `json:"math"`
	Reading string `json:"reading"`
	Focus   string `json:"focus"`
	Mock    *int   `json:"mock"`
	Desmos  *int   `json:"desmos"`
}

type vocabularySeed struct {
	Day        int    `json:"day"`
	Word       string `json:"word"`
	Definition string `json:"definition"`
	Example    string `json:"example"`
}

type contentSeed struct {
	Campaign   campaignSeed     `json:"campaign"`
	Days       []daySeed        `json:"days"`
	Topics     []topicSeed      `json:"topics"`
	Questions  []questionSeed   `json:"questions"`
	Vocabulary []vocabularySeed `json:"vocabulary"`
}

func seedContent(ctx context.Context, pool *pgxpool.Pool) error {
	path := envOr("RAINFORCE_CONTENT_SEED", "content-seed.json")
	data, err := os.ReadFile(path)
	if err != nil {
		return fmt.Errorf("read seed data %q: %w", path, err)
	}
	var seed contentSeed
	if err := json.Unmarshal(data, &seed); err != nil {
		return fmt.Errorf("parse seed data: %w", err)
	}
	startDate, err := time.Parse("2006-01-02", seed.Campaign.StartDate)
	if err != nil {
		return fmt.Errorf("parse campaign start date: %w", err)
	}

	tx, err := pool.Begin(ctx)
	if err != nil {
		return fmt.Errorf("begin content seed transaction: %w", err)
	}
	defer tx.Rollback(ctx)

	var topicCount int
	if err := tx.QueryRow(ctx, "SELECT COUNT(*) FROM topics").Scan(&topicCount); err != nil {
		return fmt.Errorf("check existing content: %w", err)
	}
	if topicCount > 0 {
		return nil
	}

	_, err = tx.Exec(ctx, `
INSERT INTO settings (id, deadline, daily_target_hours, target_total, target_rw,
                      target_math, acceptable_total, stretch_total)
VALUES (1, $1, $2, $3, $4, $5, $6, $7)
ON CONFLICT (id) DO NOTHING`,
		seed.Campaign.Deadline, seed.Campaign.DailyTargetHours, seed.Campaign.TargetTotal,
		seed.Campaign.TargetReadingWrite, seed.Campaign.TargetMath,
		seed.Campaign.AcceptableTotal, seed.Campaign.StretchTotal)
	if err != nil {
		return fmt.Errorf("seed campaign settings: %w", err)
	}

	topicTitles := make(map[string]string, len(seed.Topics))
	for _, topic := range seed.Topics {
		skills, err := json.Marshal(topic.Skills)
		if err != nil {
			return fmt.Errorf("encode skills for topic %q: %w", topic.ID, err)
		}
		prerequisites, err := json.Marshal(topic.Prerequisites)
		if err != nil {
			return fmt.Errorf("encode prerequisites for topic %q: %w", topic.ID, err)
		}
		_, err = tx.Exec(ctx, `
INSERT INTO topics (id, subject, domain, title, skills_json, prerequisites_json, summary, content_json)
VALUES ($1, $2, $3, $4, $5::jsonb, $6::jsonb, $7, $8::jsonb)`,
			topic.ID, topic.Subject, topic.Domain, topic.Title, string(skills),
			string(prerequisites), topic.Summary, string(topic.Content))
		if err != nil {
			return fmt.Errorf("seed topic %q: %w", topic.ID, err)
		}
		topicTitles[topic.ID] = topic.Title
	}

	for _, question := range seed.Questions {
		choices, err := json.Marshal(question.Choices)
		if err != nil {
			return fmt.Errorf("encode choices for question %q: %w", question.ID, err)
		}
		distractors, err := json.Marshal(question.Distractors)
		if err != nil {
			return fmt.Errorf("encode distractors for question %q: %w", question.ID, err)
		}
		hints, err := json.Marshal(question.Hints)
		if err != nil {
			return fmt.Errorf("encode hints for question %q: %w", question.ID, err)
		}
		_, err = tx.Exec(ctx, `
INSERT INTO questions (id, topic_id, domain, difficulty, stem, passage, choices_json,
                       answer_index, explanation, distractors_json, hints_json, seconds, question_type)
VALUES ($1, $2, $3, $4, $5, NULLIF($6, ''), $7::jsonb, $8, $9, $10::jsonb, $11::jsonb, $12, $13)`,
			question.ID, question.TopicID, question.Domain, question.Difficulty,
			question.Stem, question.Passage, string(choices), question.Answer,
			question.Explanation, string(distractors), string(hints), question.Seconds, question.Type)
		if err != nil {
			return fmt.Errorf("seed question %q: %w", question.ID, err)
		}
	}

	for _, day := range seed.Days {
		date := startDate.AddDate(0, 0, day.Day-1).Format("2006-01-02")
		_, err := tx.Exec(ctx, `
INSERT INTO days (day_num, date, phase, focus, math_topic_id, reading_topic_id, mock_number, desmos_index)
VALUES ($1, $2, $3, $4, $5, $6, $7, $8)`,
			day.Day, date, day.Phase, day.Focus, day.Math, day.Reading, day.Mock, day.Desmos)
		if err != nil {
			return fmt.Errorf("seed study day %d: %w", day.Day, err)
		}

		mathTitle := topicTitles[day.Math]
		readingTitle := topicTitles[day.Reading]
		tasks := []struct {
			kind, title, description, topicID, href string
			minutes, priority                       int
		}{
			{"lesson", "Math · " + mathTitle, day.Focus, day.Math, "/topic/" + day.Math, 45, 1},
			{"lesson", "Reading & Writing · " + readingTitle, day.Focus, day.Reading, "/topic/" + day.Reading, 45, 1},
			{"practice", "Mixed practice · Math + Reading & Writing", "Practise the two scheduled topics for today.", day.Math, "/practice", 30, 2},
			{"vocabulary", "Academic vocabulary · 20 words", "Study today's vocabulary and review earlier words.", "", "/vocabulary", 20, 2},
		}
		if day.Mock != nil {
			tasks[2] = struct {
				kind, title, description, topicID, href string
				minutes, priority                       int
			}{"mock", fmt.Sprintf("Official Bluebook Practice Test %d", *day.Mock), "Complete the scheduled official checkpoint and record its result.", "", "/mocks", 144, 0}
		}
		for i, task := range tasks {
			taskID := fmt.Sprintf("d%02d-%s-%d", day.Day, task.kind, i+1)
			_, err := tx.Exec(ctx, `
INSERT INTO tasks (id, day_num, sort_order, kind, title, description, topic_id, href, estimate_min, priority)
VALUES ($1, $2, $3, $4, $5, $6, NULLIF($7, ''), $8, $9, $10)`,
				taskID, day.Day, i+1, task.kind, task.title, task.description,
				task.topicID, task.href, task.minutes, task.priority)
			if err != nil {
				return fmt.Errorf("seed task %q: %w", taskID, err)
			}
		}
	}

	for _, item := range seed.Vocabulary {
		_, err := tx.Exec(ctx, `
INSERT INTO vocabulary (day_num, word, definition, example)
VALUES ($1, $2, $3, $4)`,
			item.Day, item.Word, item.Definition, item.Example)
		if err != nil {
			return fmt.Errorf("seed vocabulary %q: %w", item.Word, err)
		}
	}

	if err := tx.Commit(ctx); err != nil {
		return fmt.Errorf("commit content seed: %w", err)
	}
	return nil
}
