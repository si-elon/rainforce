package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"os"
	"strings"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
)

type app struct {
	db *pgxpool.Pool
}

func main() {
	if len(os.Args) == 2 && os.Args[1] == "-healthcheck" {
		port := envOr("GO_BACKEND_PORT", "8080")
		resp, err := http.Get("http://127.0.0.1:" + port + "/api/health")
		if err != nil {
			os.Exit(1)
		}
		defer resp.Body.Close()
		_, _ = io.Copy(io.Discard, resp.Body)
		if resp.StatusCode != http.StatusOK {
			os.Exit(1)
		}
		return
	}
	databaseURL := requiredEnv("DATABASE_URL")
	host := envOr("GO_BACKEND_HOST", "127.0.0.1")
	port := envOr("GO_BACKEND_PORT", "8080")

	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()

	pool, err := pgxpool.New(ctx, databaseURL)
	if err != nil {
		log.Fatalf("create PostgreSQL pool: %v", err)
	}
	defer pool.Close()

	if err := runMigrations(ctx, pool); err != nil {
		log.Fatalf("run migrations: %v", err)
	}
	if err := seedContent(ctx, pool); err != nil {
		log.Fatalf("seed Rainforce content: %v", err)
	}

	a := &app{db: pool}
	mux := http.NewServeMux()
	mux.HandleFunc("/api/health", a.health)
	mux.HandleFunc("/api/bootstrap", a.bootstrap)
	mux.HandleFunc("/api/counters", a.counters)
	mux.HandleFunc("/api/plan", a.plan)
	mux.HandleFunc("/api/data/inspect", a.inspect)
	mux.HandleFunc("/", a.notFound)

	server := &http.Server{
		Addr:              net.JoinHostPort(host, port),
		Handler:           corsMiddleware(mux),
		ReadHeaderTimeout: 10 * time.Second,
	}
	log.Printf("Rainforce Go backend listening on %s", server.Addr)
	if err := server.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
		log.Fatalf("serve Go backend: %v", err)
	}
}

func requiredEnv(name string) string {
	value := strings.TrimSpace(os.Getenv(name))
	if value == "" {
		log.Fatalf("required environment variable %s is not set", name)
	}
	return value
}

func envOr(name, fallback string) string {
	value := strings.TrimSpace(os.Getenv(name))
	if value == "" {
		return fallback
	}
	return value
}

func corsMiddleware(next http.Handler) http.Handler {
	allowed := map[string]bool{}
	for _, origin := range strings.Split(envOr("CORS_ALLOWED_ORIGINS", ""), ",") {
		if origin = strings.TrimSpace(origin); origin != "" {
			allowed[origin] = true
		}
	}
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		origin := r.Header.Get("Origin")
		if allowed[origin] {
			w.Header().Set("Access-Control-Allow-Origin", origin)
			w.Header().Set("Vary", "Origin")
			w.Header().Set("Access-Control-Allow-Credentials", "true")
		}
		w.Header().Set("X-Content-Type-Options", "nosniff")
		w.Header().Set("Referrer-Policy", "no-referrer")
		w.Header().Set("Content-Security-Policy", "default-src 'none'; frame-ancestors 'none'")
		w.Header().Set("Access-Control-Allow-Headers", "Content-Type")
		w.Header().Set("Access-Control-Allow-Methods", "GET,POST,PATCH,PUT,DELETE,OPTIONS")
		if r.Method == http.MethodOptions {
			w.WriteHeader(http.StatusNoContent)
			return
		}
		next.ServeHTTP(w, r)
	})
}

func writeJSON(w http.ResponseWriter, status int, value any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	if err := json.NewEncoder(w).Encode(value); err != nil {
		log.Printf("encode JSON response: %v", err)
	}
}

func (a *app) health(w http.ResponseWriter, r *http.Request) {
	ctx, cancel := context.WithTimeout(r.Context(), 3*time.Second)
	defer cancel()
	if err := a.db.Ping(ctx); err != nil {
		writeJSON(w, http.StatusServiceUnavailable, map[string]any{"ok": false, "error": "database unavailable"})
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"ok":       true,
		"runtime":  "go",
		"database": "postgresql",
	})
}

func (a *app) bootstrap(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, http.StatusOK, map[string]any{
		"version": "0.2.1",
		"routes":  []string{},
	})
}

func (a *app) counters(w http.ResponseWriter, r *http.Request) {
	ctx, cancel := context.WithTimeout(r.Context(), 3*time.Second)
	defer cancel()
	counts := map[string]int64{}
	for _, table := range []string{"settings", "days", "topics", "tasks", "questions", "vocabulary"} {
		var count int64
		if err := a.db.QueryRow(ctx, "SELECT COUNT(*) FROM "+table).Scan(&count); err != nil {
			writeJSON(w, http.StatusInternalServerError, map[string]any{"error": "could not load data counts"})
			return
		}
		counts[table] = count
	}
	writeJSON(w, http.StatusOK, counts)
}

func (a *app) plan(w http.ResponseWriter, r *http.Request) {
	ctx, cancel := context.WithTimeout(r.Context(), 3*time.Second)
	defer cancel()

	rows, err := a.db.Query(ctx, `
SELECT d.day_num, d.date, d.phase, d.focus,
       COALESCE(mt.title, ''), COALESCE(rt.title, '')
FROM days d
LEFT JOIN topics mt ON mt.id = d.math_topic_id
LEFT JOIN topics rt ON rt.id = d.reading_topic_id
ORDER BY d.day_num`)
	if err != nil {
		writeJSON(w, http.StatusInternalServerError, map[string]any{"error": "could not load study plan"})
		return
	}
	type planTask struct {
		Title     string `json:"title"`
		Completed bool   `json:"completed"`
	}
	type planDay struct {
		Day       int        `json:"day"`
		Date      string     `json:"date"`
		Phase     string     `json:"phase"`
		Focus     string     `json:"focus"`
		MathTopic string     `json:"mathTopic"`
		Reading   string     `json:"readingTopic"`
		Tasks     []planTask `json:"tasks"`
	}
	days := []planDay{}
	dayIndexes := map[int]int{}
	for rows.Next() {
		var day planDay
		if err := rows.Scan(&day.Day, &day.Date, &day.Phase, &day.Focus, &day.MathTopic, &day.Reading); err != nil {
			rows.Close()
			writeJSON(w, http.StatusInternalServerError, map[string]any{"error": "could not read study plan"})
			return
		}
		day.Tasks = []planTask{}
		dayIndexes[day.Day] = len(days)
		days = append(days, day)
	}
	if err := rows.Err(); err != nil {
		rows.Close()
		writeJSON(w, http.StatusInternalServerError, map[string]any{"error": "could not read study plan"})
		return
	}
	rows.Close()

	taskRows, err := a.db.Query(ctx, "SELECT day_num, title, completed FROM tasks ORDER BY day_num, sort_order")
	if err != nil {
		writeJSON(w, http.StatusInternalServerError, map[string]any{"error": "could not load study tasks"})
		return
	}
	for taskRows.Next() {
		var dayNum int
		var task planTask
		if err := taskRows.Scan(&dayNum, &task.Title, &task.Completed); err != nil {
			taskRows.Close()
			writeJSON(w, http.StatusInternalServerError, map[string]any{"error": "could not read study tasks"})
			return
		}
		if index, ok := dayIndexes[dayNum]; ok {
			days[index].Tasks = append(days[index].Tasks, task)
		}
	}
	if err := taskRows.Err(); err != nil {
		taskRows.Close()
		writeJSON(w, http.StatusInternalServerError, map[string]any{"error": "could not read study tasks"})
		return
	}
	taskRows.Close()

	todayDay := 1
	if len(days) > 0 {
		today := time.Now().Format("2006-01-02")
		todayDay = days[len(days)-1].Day
		for _, day := range days {
			if day.Date >= today {
				todayDay = day.Day
				break
			}
		}
	}
	var nextAction any
	if index, ok := dayIndexes[todayDay]; ok {
		for _, task := range days[index].Tasks {
			if !task.Completed {
				nextAction = map[string]any{"day": todayDay, "title": task.Title}
				break
			}
		}
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"days":       days,
		"todayDay":   todayDay,
		"nextAction": nextAction,
	})
}

func (a *app) inspect(w http.ResponseWriter, r *http.Request) {
	ctx, cancel := context.WithTimeout(r.Context(), 3*time.Second)
	defer cancel()
	var postgresVersion string
	if err := a.db.QueryRow(ctx, "SELECT version()").Scan(&postgresVersion); err != nil {
		writeJSON(w, http.StatusServiceUnavailable, map[string]any{"error": "database unavailable"})
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"database": "PostgreSQL",
		"version":  postgresVersion,
		"runtime":  "Go",
	})
}

func (a *app) notFound(w http.ResponseWriter, r *http.Request) {
	if strings.HasPrefix(r.URL.Path, "/api/") {
		writeJSON(w, http.StatusNotFound, map[string]any{"error": "backend endpoint not found"})
		return
	}
	writeJSON(w, http.StatusNotFound, map[string]any{"error": "not found"})
}

func runMigrations(ctx context.Context, pool *pgxpool.Pool) error {
	tx, err := pool.Begin(ctx)
	if err != nil {
		return fmt.Errorf("begin migration transaction: %w", err)
	}
	defer tx.Rollback(ctx)

	migration := `
CREATE TABLE IF NOT EXISTS schema_migrations (
	version INTEGER PRIMARY KEY,
	applied_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE TABLE IF NOT EXISTS settings (
	id SMALLINT PRIMARY KEY DEFAULT 1,
	deadline TEXT,
	daily_target_hours REAL,
	target_total INTEGER,
	target_rw INTEGER,
	target_math INTEGER,
	acceptable_total INTEGER,
	stretch_total INTEGER,
	theme TEXT NOT NULL DEFAULT 'system',
	text_size TEXT NOT NULL DEFAULT 'comfortable',
	density TEXT NOT NULL DEFAULT 'standard',
	updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE TABLE IF NOT EXISTS days (
	day_num INTEGER PRIMARY KEY,
	date TEXT NOT NULL UNIQUE,
	phase TEXT NOT NULL,
	focus TEXT NOT NULL,
	math_topic_id TEXT,
	reading_topic_id TEXT,
	mock_number INTEGER,
	desmos_index INTEGER
);
CREATE TABLE IF NOT EXISTS topics (
	id TEXT PRIMARY KEY,
	subject TEXT NOT NULL,
	domain TEXT NOT NULL,
	title TEXT NOT NULL,
	skills_json JSONB NOT NULL DEFAULT '[]',
	prerequisites_json JSONB NOT NULL DEFAULT '[]',
	summary TEXT NOT NULL,
	content_json JSONB NOT NULL DEFAULT '{}'
);
CREATE TABLE IF NOT EXISTS tasks (
	id TEXT PRIMARY KEY,
	day_num INTEGER NOT NULL REFERENCES days(day_num),
	sort_order INTEGER NOT NULL,
	kind TEXT NOT NULL,
	title TEXT NOT NULL,
	description TEXT NOT NULL,
	topic_id TEXT,
	href TEXT NOT NULL,
	estimate_min INTEGER NOT NULL DEFAULT 0,
	priority INTEGER NOT NULL DEFAULT 3,
	optional BOOLEAN NOT NULL DEFAULT FALSE,
	completed BOOLEAN NOT NULL DEFAULT FALSE,
	completed_at TIMESTAMPTZ,
	active BOOLEAN NOT NULL DEFAULT TRUE,
	UNIQUE(day_num, sort_order)
);
CREATE TABLE IF NOT EXISTS questions (
	id TEXT PRIMARY KEY,
	topic_id TEXT NOT NULL REFERENCES topics(id),
	domain TEXT NOT NULL,
	difficulty TEXT NOT NULL,
	stem TEXT NOT NULL,
	passage TEXT,
	choices_json JSONB NOT NULL DEFAULT '[]',
	answer_index INTEGER NOT NULL,
	explanation TEXT NOT NULL,
	distractors_json JSONB NOT NULL DEFAULT '[]',
	hints_json JSONB NOT NULL DEFAULT '[]',
	seconds INTEGER NOT NULL,
	question_type TEXT NOT NULL DEFAULT 'mcq'
);
CREATE TABLE IF NOT EXISTS vocabulary (
	id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
	day_num INTEGER NOT NULL,
	word TEXT NOT NULL UNIQUE,
	definition TEXT NOT NULL,
	example TEXT NOT NULL,
	status TEXT NOT NULL DEFAULT 'new',
	next_review TEXT,
	last_review TEXT,
	correct_streak INTEGER NOT NULL DEFAULT 0,
	ease REAL NOT NULL DEFAULT 2.5,
	reps INTEGER NOT NULL DEFAULT 0,
	lapse INTEGER NOT NULL DEFAULT 0
);
INSERT INTO schema_migrations(version, applied_at)
VALUES (1, NOW())
ON CONFLICT (version) DO NOTHING;
`
	if _, err := tx.Exec(ctx, migration); err != nil {
		return fmt.Errorf("execute migration 1: %w", err)
	}
	return tx.Commit(ctx)
}
