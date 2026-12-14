// Package calendar resolves a bounded iCalendar feed into local schedule rows.
// Recurrences run on the source wall clock so DST never shifts a weekly class.
package calendar

import (
	"crypto/sha256"
	"errors"
	"fmt"
	"sort"
	"strings"
	"time"
	_ "time/tzdata"

	ical "github.com/emersion/go-ical"
	"github.com/teambition/rrule-go"
	"github.com/walkerkiller/coursive/daemon/internal/store"
)

var invalid = errors.New("日历格式、时区或重复规则无效")
var limit = errors.New("日历过大，请按学期导出（最多 1000 项）")

const clock = "20060102T150405"

type transition struct {
	start    time.Time
	from, to int
}
type zone struct {
	loc     *time.Location
	changes []transition
}

func offset(p *ical.Prop) (int, error) {
	if p == nil {
		return 0, invalid
	}
	v, e := time.Parse("-0700", p.Value)
	if e != nil {
		return 0, invalid
	}
	_, seconds := v.Zone()
	return seconds, nil
}
func wall(value string) (time.Time, error) {
	layout := clock
	if len(value) == 8 {
		layout = "20060102"
	}
	return time.Parse(layout, strings.TrimSuffix(value, "Z"))
}
func rule(raw string, start time.Time) (rrule.Next, error) {
	if len(raw) > 512 || strings.Contains(raw, "BYSECOND=") || strings.Contains(raw, "BYMINUTE=") {
		return nil, invalid
	}
	opt, e := rrule.StrToROption(raw)
	if e != nil || opt.Freq > rrule.DAILY || opt.Interval > 366 || opt.Count > 10000 {
		return nil, invalid
	}
	opt.Dtstart = start
	r, e := rrule.NewRRule(*opt)
	if e != nil {
		return nil, invalid
	}
	return r.Iterator(), nil
}

func resolveZone(id string, defs map[string]*ical.Component, local *time.Location) (zone, error) {
	if id == "" {
		return zone{loc: local}, nil
	}
	def := defs[id]
	if def == nil || len(def.Children) == 0 {
		loc, e := time.LoadLocation(id)
		if e != nil {
			return zone{}, invalid
		}
		return zone{loc: loc}, nil
	}
	var z zone
	for _, part := range def.Children {
		if part.Name != "STANDARD" && part.Name != "DAYLIGHT" {
			continue
		}
		props := part.Props
		from, e := offset(props.Get("TZOFFSETFROM"))
		if e != nil {
			return z, e
		}
		to, e := offset(props.Get("TZOFFSETTO"))
		if e != nil {
			return z, e
		}
		start := props.Get("DTSTART")
		if start == nil {
			return z, invalid
		}
		at, e := wall(start.Value)
		if e != nil {
			return z, invalid
		}
		add := func(t time.Time) { z.changes = append(z.changes, transition{t, from, to}) }
		add(at)
		for _, dates := range props["RDATE"] {
			for _, v := range strings.Split(dates.Value, ",") {
				t, e := wall(v)
				if e != nil {
					return z, invalid
				}
				add(t)
			}
		}
		if rec := props.Get("RRULE"); rec != nil {
			if !strings.Contains(rec.Value, "FREQ=YEARLY") {
				return z, invalid
			}
			next, e := rule(rec.Value, at)
			if e != nil {
				return z, e
			}
			for range 512 {
				t, ok := next()
				if !ok || t.Year() > 2200 {
					break
				}
				add(t)
			}
		}
	}
	if len(z.changes) == 0 {
		return z, invalid
	}
	sort.Slice(z.changes, func(i, j int) bool { return z.changes[i].start.Before(z.changes[j].start) })
	return z, nil
}
func (z zone) instant(v time.Time) time.Time {
	loc := z.loc
	if loc == nil {
		offset := z.changes[0].from
		for _, change := range z.changes {
			if change.start.After(v) {
				break
			}
			offset = change.to
		}
		loc = time.FixedZone("", offset)
	}
	return time.Date(v.Year(), v.Month(), v.Day(), v.Hour(), v.Minute(), v.Second(), 0, loc)
}
func Parse(data string, local *time.Location) ([]store.ScheduleItem, error) {
	if len(data) > 2<<20 {
		return nil, limit
	}
	cal, e := ical.NewDecoder(strings.NewReader(strings.TrimPrefix(data, "\ufeff"))).Decode()
	if e != nil {
		return nil, invalid
	}
	defs := map[string]*ical.Component{}
	for _, c := range cal.Children {
		if c.Name == "VTIMEZONE" {
			if id := c.Props.Get("TZID"); id != nil {
				defs[id.Value] = c
			}
		}
	}
	zones := map[string]zone{"UTC": {loc: time.UTC}}
	var rows []store.ScheduleItem
	seen := map[string]int{}
	overrides := map[string]ical.Props{}
	for _, event := range cal.Events() {
		if rec := event.Props.Get("RECURRENCE-ID"); rec != nil {
			uid, _ := event.Props.Text("UID")
			overrides[uid+"|"+rec.Value] = event.Props
		}
	}
	work := 0
	for _, event := range cal.Events() {
		props := event.Props
		if props.Get("RECURRENCE-ID") != nil {
			continue
		}
		uid, _ := props.Text("UID")
		if uid == "" {
			return nil, invalid
		}
		if v := props.Get("STATUS"); v != nil && v.Value == "CANCELLED" {
			continue
		}
		start := props.Get("DTSTART")
		if start == nil {
			return nil, invalid
		}
		first, e := wall(start.Value)
		if e != nil {
			return nil, invalid
		}
		allDay := len(start.Value) == 8
		tz := start.Params.Get("TZID")
		if strings.HasSuffix(start.Value, "Z") {
			tz = "UTC"
		}
		if tz == "" && !allDay {
			if v := cal.Props.Get("X-WR-TIMEZONE"); v != nil {
				tz = v.Value
			}
		}
		z, ok := zones[tz]
		if !ok {
			z, e = resolveZone(tz, defs, local)
			if e != nil {
				return nil, e
			}
			zones[tz] = z
		}
		skip := map[time.Time]bool{}
		for _, ex := range props["EXDATE"] {
			for _, v := range strings.Split(ex.Value, ",") {
				t, e := wall(v)
				if e != nil {
					return nil, invalid
				}
				skip[t] = true
			}
		}
		occurrences := []time.Time{first}
		if rec := props.Get("RRULE"); rec != nil {
			next, e := rule(rec.Value, first)
			if e != nil {
				return nil, e
			}
			occurrences = nil
			for {
				t, ok := next()
				if !ok {
					break
				}
				if !strings.Contains(rec.Value, "COUNT=") && !strings.Contains(rec.Value, "UNTIL=") && t.After(first.AddDate(2, 0, 0)) {
					break
				}
				if len(occurrences) >= 1000 {
					return nil, limit
				}
				occurrences = append(occurrences, t)
			}
		}
		for _, dates := range props["RDATE"] {
			for _, v := range strings.Split(dates.Value, ",") {
				t, e := wall(v)
				if e != nil {
					return nil, invalid
				}
				occurrences = append(occurrences, t)
			}
		}
		emitted := map[time.Time]bool{}
		for index, t := range occurrences {
			work++
			if work > 5000 {
				return nil, limit
			}
			if skip[t] || emitted[t] {
				continue
			}
			emitted[t] = true
			p := props
			key := t.Format(clock)
			if allDay {
				key = t.Format("20060102")
			} else if strings.HasSuffix(start.Value, "Z") {
				key += "Z"
			}
			if changed := overrides[uid+"|"+key]; changed != nil {
				if s := changed.Get("STATUS"); s != nil && s.Value == "CANCELLED" {
					continue
				}
				p = changed
				if at := changed.Get("DTSTART"); at != nil {
					t, e = wall(at.Value)
					if e != nil {
						return nil, invalid
					}
				}
			}
			title, _ := p.Text("SUMMARY")
			description, _ := p.Text("DESCRIPTION")
			if title == "" {
				title, _ = props.Text("SUMMARY")
			}
			if title == "" || len([]rune(title)) > 80 || len(description) > 16000 {
				return nil, invalid
			}
			due := ""
			if !allDay {
				t = z.instant(t).In(local)
				due = t.Format("15:04")
			}
			id := fmt.Sprintf("ics-%x-%d", sha256.Sum256([]byte(uid)), index)
			row := store.ScheduleItem{ID: id, Title: title, Detail: description, Kind: "task", DueDate: t.Format("2006-01-02"), DueTime: due, TMs: -1}
			if i, ok := seen[id]; ok {
				rows[i] = row
				continue
			}
			if len(rows) >= 1000 {
				return nil, limit
			}
			seen[id] = len(rows)
			rows = append(rows, row)
		}
	}
	return rows, nil
}
