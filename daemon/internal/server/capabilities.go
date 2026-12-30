package server

import (
	"context"
	"crypto/rand"
	"database/sql"
	_ "embed"
	"encoding/json"
	"errors"
	"net/http"
	"regexp"
	"slices"
	"strings"
)

// capability is one row of agent/src/tool-registry/capabilities.json, which is
// where to change it (docs/specs/0061-capability-gateway.md).
type capability struct {
	ID     string `json:"id"`
	Title  string `json:"title"`
	Effect string `json:"effect"`
	// Where names the page on which only the learner can do this.
	Where string `json:"where,omitempty"`
	// Tools are the external tools that already do this.
	Tools []string `json:"tools,omitempty"`
	// Op is the operation a window of the app runs with Input.
	Op    string     `json:"op,omitempty"`
	Input *argSchema `json:"input,omitempty"`
	// Remote is what another device of the same owner may ask for.
	Remote *argSchema `json:"remote,omitempty"`
}

//go:embed capabilities_gen.json
var capabilityRegistry []byte

var capabilities = func() (rows []capability) {
	if err := json.Unmarshal(capabilityRegistry, &rows); err != nil {
		panic(err)
	}
	return rows
}()

// argSchema is the part of JSON Schema that the registry uses. An object never
// takes a property it does not list.
type argSchema struct {
	Type        string                `json:"type"`
	Description string                `json:"description,omitempty"`
	Enum        []string              `json:"enum,omitempty"`
	Pattern     string                `json:"pattern,omitempty"`
	Minimum     *float64              `json:"minimum,omitempty"`
	Maximum     *float64              `json:"maximum,omitempty"`
	Properties  map[string]*argSchema `json:"properties,omitempty"`
	Required    []string              `json:"required,omitempty"`
}

// problem says what is wrong with value, or returns "".
func (s *argSchema) problem(name string, value any) string {
	switch v := value.(type) {
	case map[string]any:
		if s.Type != "object" {
			break
		}
		for _, key := range s.Required {
			if _, ok := v[key]; !ok {
				return "缺少 " + key
			}
		}
		for key, item := range v {
			p := s.Properties[key]
			if p == nil {
				return "不支持的参数 " + key
			}
			if why := p.problem(key, item); why != "" {
				return why
			}
		}
		return ""
	case string:
		if s.Type != "string" || len(v) > 256 {
			break
		}
		if len(s.Enum) > 0 && !slices.Contains(s.Enum, v) {
			return name + " 只能是 " + strings.Join(s.Enum, "、")
		}
		if s.Pattern != "" && !regexp.MustCompile(s.Pattern).MatchString(v) {
			break
		}
		return ""
	case float64:
		if s.Type != "number" || (s.Minimum != nil && v < *s.Minimum) || (s.Maximum != nil && v > *s.Maximum) {
			break
		}
		return ""
	}
	return name + " 的值无效"
}

// externalUse says how an external assistant does this: by calling it, with
// one of its tools, or not at all because only the learner may. It is empty
// for what external assistants cannot do yet.
func (c *capability) externalUse() string {
	switch {
	case c.Effect == "human":
		return "learner_only"
	case c.Op != "":
		return "call_capability"
	case len(c.Tools) > 0:
		return "tool"
	}
	return ""
}

// refusal says why an external assistant may not call c under this trust mode,
// or returns "".
func (c *capability) refusal(trust string) string {
	switch c.externalUse() {
	case "learner_only":
		return "这项操作只能由用户在 Coursive 中完成"
	case "tool":
		return "请改用工具 " + strings.Join(c.Tools, "、")
	case "":
		return "这项能力还没有开放给外部助手"
	}
	if trust != "full" {
		return "需要用户在 Coursive 的外部助手权限中选择完全信任"
	}
	return ""
}

func findCapability(id string) (*capability, error) {
	for i := range capabilities {
		if capabilities[i].ID == id {
			return &capabilities[i], nil
		}
	}
	return nil, apiError{404, "没有这项能力，请用 find_capabilities 查找"}
}

type capabilitySummary struct {
	ID     string   `json:"id"`
	Title  string   `json:"title"`
	Effect string   `json:"effect"`
	Use    string   `json:"use"`
	Tools  []string `json:"tools,omitempty"`
	Where  string   `json:"where,omitempty"`
}

func (c *capability) summary() capabilitySummary {
	return capabilitySummary{c.ID, c.Title, c.Effect, c.externalUse(), c.Tools, c.Where}
}

func (s *Server) findCapabilities(w http.ResponseWriter, r *http.Request) (any, error) {
	var q struct {
		Query string `json:"query"`
	}
	if err := deskBody(w, r, &q); err != nil {
		return nil, err
	}
	words := strings.Fields(strings.ToLower(q.Query))
	found := []capabilitySummary{}
	for i := range capabilities {
		c := &capabilities[i]
		text := strings.ToLower(c.ID + " " + c.Title + " " + strings.Join(c.Tools, " "))
		if c.externalUse() != "" && !slices.ContainsFunc(words, func(word string) bool { return !strings.Contains(text, word) }) {
			found = append(found, c.summary())
		}
	}
	return map[string]any{"capabilities": found}, nil
}

func (s *Server) describeCapability(w http.ResponseWriter, r *http.Request) (any, error) {
	var q struct {
		ID string `json:"id"`
	}
	if err := deskBody(w, r, &q); err != nil {
		return nil, err
	}
	c, err := findCapability(q.ID)
	if err != nil {
		return nil, err
	}
	return struct {
		capabilitySummary
		Input *argSchema `json:"input,omitempty"`
	}{c.summary(), c.Input}, nil
}

// capabilityOutcome is what became of a call. RequestID reads it again.
type capabilityOutcome struct {
	uiOutcome
	RequestID string `json:"request_id"`
	Where     string `json:"where,omitempty"`
}

// callCapability runs one capability for an external assistant. It is called
// with bridge.mu held and releases it while the app works.
func (s *Server) callCapability(w http.ResponseWriter, r *http.Request, g appGrant) (any, error) {
	var q struct {
		ID      string         `json:"id"`
		Args    map[string]any `json:"args"`
		Request string         `json:"request_id"`
		Epoch   string         `json:"expected_epoch"`
	}
	if err := deskBody(w, r, &q); err != nil {
		return nil, err
	}
	c, err := findCapability(q.ID)
	if err != nil {
		return nil, err
	}
	if q.Request == "" {
		q.Request = rand.Text()
	}
	if len(q.Request) > 128 {
		return nil, badRequest("请求编号过长")
	}
	out := capabilityOutcome{RequestID: q.Request, Where: c.Where}
	out.State, out.Reason = "refused", c.refusal(s.bridge.trust.Mode)
	if out.Reason != "" {
		return out, nil
	}
	if q.Args == nil {
		q.Args = map[string]any{}
	}
	if why := c.Input.problem(c.ID, q.Args); why != "" {
		return nil, badRequest(why)
	}
	if out.Reason, err = s.missingTarget(r.Context(), c, q.Args); err != nil || out.Reason != "" {
		return out, err
	}
	q.Args["op"] = c.Op
	op, err := json.Marshal(q.Args)
	if err != nil {
		return nil, err
	}
	// Another session or the resident assistant cannot read or repeat this one.
	id := externalCommand + digest([]byte(g.Session + "|" + q.Request))[:32]
	outcome, err := func() (uiOutcome, error) {
		s.bridge.mu.Unlock()
		defer s.bridge.mu.Lock()
		return s.runInView(r.Context(), uiCommandRequest{ID: id, Epoch: q.Epoch, Op: op}, sessionLabel(g.Session))
	}()
	if err != nil {
		return nil, err
	}
	s.bridge.audit.record("call_capability", "", outcome.State, c.ID)
	// The learner may have withdrawn the grant while the app worked.
	_, live := s.bridge.grants[appBearer(r)]
	allow, shown := s.externalView(r.Context(), g), []leasedView{}
	for _, v := range outcome.Views {
		if live && allow(&v.uiView) {
			shown = append(shown, v)
		}
	}
	outcome.Views = shown
	out.uiOutcome = outcome
	return out, nil
}

// missingTarget says what c needs before the app can run it with args.
func (s *Server) missingTarget(ctx context.Context, c *capability, args map[string]any) (string, error) {
	need := func(key string, load func(id string) error) (string, error) {
		id, _ := args[key].(string)
		if id == "" {
			return "缺少 " + key, nil
		}
		err := load(id)
		if errors.Is(err, sql.ErrNoRows) {
			return "找不到 " + key + " 指向的内容", nil
		}
		return "", err
	}
	switch c.Op {
	case "open":
		switch args["target"] {
		case "course":
			return need("course_id", func(id string) error { _, err := s.St.Course(ctx, id); return err })
		case "lecture", "canvas":
			return need("lecture_id", func(id string) error { _, err := s.St.Lecture(ctx, id); return err })
		case "note":
			return need("note_id", func(id string) error { _, err := s.St.Note(ctx, id); return err })
		}
	case "player":
		key := map[any]string{"seek": "seconds", "speed": "rate"}[args["action"]]
		if _, ok := args[key]; key != "" && !ok {
			return "缺少 " + key, nil
		}
	}
	return "", nil
}

func sessionLabel(session string) string { return "MCP · " + session[:min(8, len(session))] }
